#!/bin/bash

# print the usage of the api keys stored in build/config.json
exeDir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
configFile="${exeDir}/../../build/config.json"

for tool in curl jq
do
    if ! [ -x "$(command -v ${tool})" ]
    then
        echo "Error: ${tool} is not installed"
        exit 1
    fi
done

if [ ! -f "${configFile}" ]
then
    echo "Error: ${configFile} not found"
    exit 1
fi

# jq helper functions: format unix timestamps and mark unlimited values (-1)
jqDefs='def ts: strflocaltime("%Y-%m-%d %H:%M:%S"); def lim: if . == -1 then "unlimited" else tostring end;'

# return the value of the given key from config.json (empty if the key is missing or null)
function getKey()
{
    jq -r --arg key "${1}" '.[$key] // empty' "${configFile}"
}

# run curl with the given arguments and print the response body
function request()
{
    local response httpCode body message

    response=$(curl -s --max-time 15 -w '\n%{http_code}' "${@}")
    httpCode="${response##*$'\n'}"
    body="${response%$'\n'*}"

    if [[ "${httpCode}" != 2* ]]
    then
        message=$(echo "${body}" | jq -r '(.message // .error // .errors // .detail // empty) | tostring' 2> /dev/null | head -n 1)
        echo "Error: HTTP ${httpCode} ${message}"
        return 1
    fi

    echo "${body}"
}

function printUsage()
{
    local filter="${1}"
    local response
    shift

    if response=$(request "${@}")
    then
        echo "${response}" | jq -r "${jqDefs} ${filter}" 2> /dev/null || echo "Error: unexpected response"
    else
        echo "${response}"
    fi
}

# print a static limit for services that do not provide an endpoint for the usage
function printStatic()
{
    if [ -n "$(getKey "${2}")" ]
    then
        echo "# ${1}"
        echo "${3} (static value, not queried)"
        echo ""
    fi
}

# used by subfinder
printStatic "alienvault.com" "alienvault_com" "no published limit"
printStatic "bevigil.com" "bevigil_com" "50/month"
printStatic "bufferover.run" "bufferover_run" "100/month"
printStatic "dnsdumpster.com" "dnsdumpster_com" "50/day"
printStatic "fullhunt.io" "fullhunt_io" "100/month"

# used by github_get_organisation_member (core, search), github_search_accounts (search) and subfinder (code_search)
github=$(getKey "github_com")
if [ -n "${github}" ]
then
    echo "# github.com"
    printUsage '.resources | ("core", "search", "code_search") as $pool | .[$pool] | "\($pool): \(.used)/\(.limit) (\(.remaining) remaining) -> reset \(.reset | ts)"' \
        "https://api.github.com/rate_limit" -H "Authorization: Bearer ${github}"
    echo ""
fi

# used by grayhatwarfare_get_buckets
if [ -n "$(getKey "grayhatwarfare_com")" ]
then
    echo "# grayhatwarfare.com"
    echo "usage can not be queried using the api"
    echo ""
fi

# used by hunter_get_emails (domain-search consumes searches)
hunter=$(getKey "hunter_io")
if [ -n "${hunter}" ]
then
    echo "# hunter.io"
    printUsage '.data | .requests.searches as $s | "searches: \($s.used)/\($s.available) (\($s.remaining // ($s.available - $s.used)) remaining) -> reset \(.reset_date)"' \
        "https://api.hunter.io/v2/account" -H "X-API-KEY: ${hunter}"
    echo ""
fi

# used by subfinder
printStatic "leakix.net" "leakix_net" "3000/month"

# used by subfinder
netlas=$(getKey "netlas_io")
if [ -n "${netlas}" ]
then
    echo "# netlas.io"
    printUsage '"requests: \(.requests_left.remained | lim)/\(.requests_left.limit | lim) remaining -> reset \(.requests_left.will_be_updated // "n/a")", "coins: \(.coins.left | lim)/\(.coins.plan_coins_amount | lim) remaining -> reset \(.coins.next_time_coins_will_be_updated // "n/a")"' \
        "https://app.netlas.io/api/users/profile_data/" -H "Authorization: Bearer ${netlas}"
    echo ""
fi

# used by networksdb_get_company_names_from_domain and networksdb_get_ipranges_from_company (one request per found organisation)
networksdb=$(getKey "networksdb_io")
if [ -n "${networksdb}" ]
then
    echo "# networksdb.io"
    printUsage '"\(.req_count)/\(.req_limit) (\(.req_limit - .req_count) remaining) -> reset \(.resets_at)"' \
        "https://networksdb.io/api/key" -H "X-Api-Key: ${networksdb}"
    echo ""
fi

# used by securitytrails_get_ip_history and subfinder
securitytrails=$(getKey "securitytrails_com")
if [ -n "${securitytrails}" ]
then
    echo "# securitytrails.com"
    printUsage '"\(.current_monthly_usage)/\(.allowed_monthly_usage) (\(.allowed_monthly_usage - .current_monthly_usage) remaining) -> per month"' \
        "https://api.securitytrails.com/v1/account/usage" -H "APIKEY: ${securitytrails}"
    echo ""
fi

# used by shodan_get_* modules and subfinder (only query credits are consumed, the api key has to be passed as parameter)
shodan=$(getKey "shodan_io")
if [ -n "${shodan}" ]
then
    echo "# shodan.io"
    printUsage 'if .usage_limits.query_credits < 0 then "query credits: \(.query_credits) remaining -> plan \(.plan)" else "query credits: \(.usage_limits.query_credits - .query_credits)/\(.usage_limits.query_credits) (\(.query_credits) remaining) -> plan \(.plan)" end' \
        "https://api.shodan.io/api-info?key=${shodan}"
    echo ""
fi

# used by tomba_get_emails (domain-search consumes domain requests)
tombata=$(getKey "tomba_io_ta")
tombats=$(getKey "tomba_io_ts")
if [ -n "${tombata}" ] && [ -n "${tombats}" ]
then
    echo "# tomba.io"
    printUsage '.data | .requests.domains as $d | "searches: \($d.used)/\($d.available) (\($d.available - $d.used) remaining) -> reset \(.expired)"' \
        "https://api.tomba.io/v1/me" -H "X-Tomba-Key: ${tombata}" -H "X-Tomba-Secret: ${tombats}"
    echo ""
fi

# used by urlscan_get_rootdomains_* modules (urlscan_get_rootdomains_from_company sends up to 20 search requests) and subfinder
urlscan=$(getKey "urlscan_io")
if [ -n "${urlscan}" ]
then
    echo "# urlscan.io"
    printUsage '.limits.search | ("minute", "hour", "day") as $period | select(.[$period] != null) | .[$period] | "search per \($period): \(.used)/\(.limit) (\(.limit - .used) remaining)"' \
        "https://urlscan.io/user/quotas" -H "API-Key: ${urlscan}"
    echo ""
fi

# used by validin_get_* modules (around 5 queries per domain)
validin=$(getKey "validin_com")
if [ -n "${validin}" ]
then
    echo "# validin.com"
    printUsage '.remaining | "daily: \(.daily) remaining -> reset \(.next_daily_reset | ts)", "monthly: \(.monthly) remaining -> reset \(.next_monthly_reset | ts)"' \
        "https://app.validin.com/api/profile/usage" -H "Authorization: Bearer ${validin}"
    echo ""
fi

# used by subfinder
printStatic "virustotal.com" "virustotal_com" "500/day"

# used by zoomeye_get_rootdomains_from_domain and subfinder
zoomeye=$(getKey "zoomeye_ai")
if [ -n "${zoomeye}" ]
then
    echo "# zoomeye.ai"
    printUsage '.data.subscription | "zoomeye points: \(.zoomeye_points) remaining", "general points: \(.points) remaining", "plan: \(.plan) -> ends \(.end_date)"' \
        -X POST "https://api.zoomeye.ai/v2/userinfo" -H "API-KEY: ${zoomeye}"
    echo ""
fi

