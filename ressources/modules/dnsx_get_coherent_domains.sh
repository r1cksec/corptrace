#!/bin/bash

if [ ${#} -ne 2 ]
then
    echo "usage: ${0} fileDomain outputDirectory"
    echo "fileDomain: File containing domains, one per line"
    exit 1
fi

domainFile="${1}"
outputDir="${2}"
hosts=$(cat "${domainFile}" | sort -u)

# -a is required, otherwise dnsx does not return A records when other record types are requested
dnsxResults=$(dnsx -j -silent -l "${domainFile}" -a -mx -ns -asn)

tempDir=$(echo "/tmp/curl-results-"$(date +"%Y-%m-%d_%T"))
tempResult="${tempDir}/result.csv"
mkdir -p "${tempDir}"

echo "Hostname ; Whois Domain ; Whois IP ; Mailserver ; NS Server ; ASN ; Effective URL ; Copyright ; Title ; Google Adsense ; Google Analytics ; Social Media ; Favicon" > "${tempResult}"

for domain in ${hosts}
do
    sleep 3

    # reset values
    hostResolveAble=""
    ipWhois=""
    mxHost=""
    nsHost=""
    asn=""
    effectiveUrl=""
    copyright=""
    httpTitle=""
    googleAdsense=""
    googleAnalytics=""
    socialMedia=""
    faviconHash=""
    domainWhois=""
 
    # get IPv4 (remove non printable characters)
    ipAddress=$(echo "${dnsxResults}" | jq -r --arg dom "${domain}" 'select(.host == $dom) | .a[]? // empty' | tr '\n' ' ' | sed 's/[^[:print:]]//g' )
 
    # get mailserver
    mxHost=$(echo "${dnsxResults}" | jq -r --arg dom "${domain}" 'select(.host == $dom) | .mx[]? // empty' | tr '\n' ' ' | sed 's/[^[:print:]]//g')

    # get nameserver
    nsHost=$(echo "${dnsxResults}" | jq -r --arg dom "${domain}" 'select(.host == $dom) | .ns[]? // empty' | tr '\n' ' ' | sed 's/[^[:print:]]//g')

    ipWhois=$(echo "${dnsxResults}" | jq -r --arg dom "${domain}" 'select(.host == $dom) | .asn["as-name"]? // empty' | tr '\n' ' ' | sed 's/[^[:print:]]//g')
 
    # get ASN (replace null by empty value)
    asn=$(echo "${dnsxResults}" | jq -r --arg dom "${domain}" 'select(.host == $dom) | .asn["as-number"]? // empty' | tr '\n' ' ' | sed 's/[^[:print:]]//g' | grep -v "jq: error ")
 
    # check if host can be resolved to ip address
    if [ -n "${ipAddress}" ]
    then
        # run curl
        tmpFile="${tempDir}/${domain}.html"
        curlOut=$(curl --connect-timeout 10 --max-time 10 -s -L -A "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/84.0.4147.105 Safari/537.36" -o "${tmpFile}" --write-out '%{http_code} %{url_effective}' "${domain}")
        httpStatus=$(echo "${curlOut}" | cut -d " " -f 1)
        effectiveUrl=$(echo "${curlOut}" | cut -d " " -f 2 | tr -d '\n' | sed 's/;//g')

        if [ -f "${tmpFile}" ]
        then
            # grep copyright (remove non printable characters)
            copyright=$(cat "${tmpFile}" | grep -Eio "[^<>\"']*©[^<>\"']*" | tail -n 1 | tr '\n' ' ' | sed 's/[;*-]/ /g' | sed 's/[^[:print:]]//g')

            # grep title
            httpTitle=$(cat "${tmpFile}" | grep -Eio "<title>(.*)</title>" | cut -d ">" -f 2 | cut -d "<" -f1 | tr '\n' ' ' | sed 's/[;*-]/ /g' | sed 's/[^[:print:]]//g')

            # grep Google Adsense
            googleAdsense=$(cat "${tmpFile}" | grep -Eio "pub-[0-9]{16}" | tr '\n' ',')

            # grep Google Analytics
            googleAnalytics=$(cat "${tmpFile}" | grep -Eio "UA-[0-9]{9}-[0-9]" | tr '\n' ',')

            # grep social media profiles
            socialMedia=$(cat "${tmpFile}" | grep -Eio "(linkedin\.com|youtube\.com|facebook\.com|github\.com|xing\.com)/[^?<>'\" ]*" | tr '\n' ',' | sed 's/;//g' | sed 's/[^[:print:]]//g')
        fi

        # get favicon hash in shodan format (searchable using http.favicon.hash:<hash>)
        # skip if the webserver could not be reached (http status 000)
        if [ -n "${effectiveUrl}" ] && [ "${httpStatus}" != "000" ]
        then
            faviconHash=$(get_favicon_shodan_hash "${effectiveUrl}" 2> /dev/null)
        fi
    fi

    # get whois of domain
    domainWhois=$(whois "${domain}" 2> /dev/null)
    organisation=$(echo "${domainWhois}" | grep "^Registrant Organization: " | awk -F ": " '{print $2}' | sed 's/[^[:print:]]//g')

    # rerun whois command using another source, if result is empty
    if [ -z "${organisation}" ];
    then
        organisation=$(curl -s "https://www.whois.com/whois/${domain}" | grep -i "Registrant Organization: " | awk -F ": " '{print $2}' | sed 's/[^[:print:]]//g' 2> /dev/null)
    fi

    # print csv results
    echo "${domain} ; ${organisation} ; ${ipWhois} ; ${mxHost} ; ${nsHost} ; ${asn} ; ${effectiveUrl} ; ${copyright} ; ${httpTitle} ; ${googleAdsense} ; ${googleAnalytics} ; ${socialMedia} ; ${faviconHash}" >> "${tempResult}"
done

# copy result csv to output directory
resultFileName=$(echo "${domainFile}" | sed 's/\//_/g' | sed 's/.txt//g')
cp "${tempResult}" "${outputDir}/${resultFileName}.csv"

echo "Results:"
echo ""

# print coherent domains:
# values that occur for more than one domain within the same column (exact match)
# the mailserver, nameserver, google adsense, google analytics and social media columns
# can contain several values, each value is compared on its own
PURPLE='\033[0;35m'
NC='\033[0m'

awk -F ";" -v purple="${PURPLE}" -v nc="${NC}" '
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }

# read column names from header
NR == 1 { for (i = 2; i <= NF; i++) names[i] = trim($i); next }

{
    domain = trim($1)

    for (i = 2; i <= NF; i++)
    {
        value = trim($i)

        # skip empty values, whitespace, control characters and commas
        if (value ~ /^[[:space:][:cntrl:],]*$/) continue

        # columns 4 (mailserver) and 5 (nameserver) contain space separated hosts
        # columns 10 (google adsense), 11 (google analytics) and 12 (social media) contain comma separated values
        if (i == 4 || i == 5 || i == 10 || i == 11 || i == 12)
            n = split(value, parts, /[[:space:],]+/)
        else
        {
            n = 1
            parts[1] = value
        }

        for (j = 1; j <= n; j++)
        {
            # skip empty parts (e.g. caused by a trailing comma)
            if (parts[j] == "") continue

            key = i ";" parts[j]

            # count every domain only once per value
            if (!((key, domain) in seen))
            {
                seen[key, domain] = 1
                count[key]++
                domains[key] = domains[key] "\n" domain
            }
        }
    }
}

END {
    for (key in count)
    {
        if (count[key] > 1)
        {
            column = substr(key, 1, index(key, ";") - 1)
            value = substr(key, index(key, ";") + 1)
            printf "%s%s: %s%s%s\n\n", purple, names[column], value, nc, domains[key]
        }
    }
}' "${tempResult}"

rm -r "${tempDir}"

