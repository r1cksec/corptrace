#!/bin/bash

if [ ${#} -eq 2 ]
then
    read -p "Enter urlscan.io ApiKey: " apiKey
elif [ ${#} -eq 3 ]
then
    apiKey=${3}
else
    echo "usage: ${0} 'companyName' outputDirectory [apiKey]"
    echo "Run curl command and retrieve rootdomains from urlscan.io"
    exit 1
fi

# results per request and maximal amount of requests per search (limits the api quota usage)
pageSize=100
maxPages=10

tempDir=$(mktemp -d)

# urlscan uses the elasticsearch query string syntax (convert to lower case and escape special chars)
function escapeQuery()
{
    echo "${1}" | tr '[:upper:]' '[:lower:]' | sed 's/[][+=&|><!(){}^"~*?:\\/-]/\\&/g'
}

# run search query and write the results of all pages to the given json file
function searchAllPages()
{
    local query="${1}"
    local jsonFile="${2}"
    local searchAfter=""
    local response=""
    local count=0

    : > "${tempDir}/pages"
    rm -f "${tempDir}/error"

    for ((page = 1; page <= maxPages; page++))
    do
        # the query is url encoded by curl
        local curlArgs=(-s -G "https://urlscan.io/api/v1/search/" -H "API-Key: ${apiKey}" --data-urlencode "q=${query}" --data-urlencode "size=${pageSize}")

        if [ -n "${searchAfter}" ]
        then
            curlArgs+=(--data-urlencode "search_after=${searchAfter}")
        fi

        response=$(curl "${curlArgs[@]}")

        # stop on errors (e.g. invalid api key or exceeded quota) and keep the error message
        if ! echo "${response}" | jq -e '.results | type == "array"' > /dev/null 2>&1
        then
            echo "${response}" > "${tempDir}/error"
            break
        fi

        echo "${response}" | jq -c '.results' >> "${tempDir}/pages"

        # the last page contains less results than requested
        count=$(echo "${response}" | jq '.results | length')

        if [ "${count}" -lt "${pageSize}" ]
        then
            break
        fi

        # next page starts after the sort values of the last result
        searchAfter=$(echo "${response}" | jq -r '.results[-1].sort | map(tostring) | join(",")')
    done

    if [ -f "${tempDir}/error" ]
    then
        jq -c -s --rawfile error "${tempDir}/error" '{results: (add // []), error: $error}' "${tempDir}/pages" > "${jsonFile}"
    else
        jq -c -s '{results: (add // [])}' "${tempDir}/pages" > "${jsonFile}"
    fi
}

# print rootdomains of the tasked and the final page domain (ip addresses are skipped and use apexDomain of urlscan in order to handle public suffixes like co.uk)
function getRootdomains()
{
    jq -r '.results[] | .task, .page
           | select(. != null and (.domain // "") != "")
           | select(.domain | test("^[0-9.]+$") | not)
           | (.apexDomain // (.domain | split(".") | .[-2:] | join(".")))' "${1}"
}

companyNameOld="${1}"
outPath="${2}"

# add * to company name for wildcard search
companyName="*$(escapeQuery "${companyNameOld}" | sed 's/ /*/g')*"
firstCompanyName=$(escapeQuery "$(echo "${companyNameOld}" | cut -d " " -f 1)")

saveFile="$(echo "${companyNameOld}" | sed 's/[^[:alnum:]]/_/g')"
jsonDomain="${outPath}/urlscan-rootdomains-domain-${saveFile}.json"
jsonFile="${outPath}/urlscan-rootdomains-filename-${saveFile}.json"

# search using domain: filter
searchAllPages "domain:${companyName}" "${jsonDomain}"

# search using filename: filter
searchAllPages "filename:${firstCompanyName}.*" "${jsonFile}"

# print results of both searches
{
    getRootdomains "${jsonDomain}"
    getRootdomains "${jsonFile}"
} | sort -u

rm -r "${tempDir}"

