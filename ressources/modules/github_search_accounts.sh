#!/bin/bash

if [ ${#} -ne 1 ] && [ ${#} -ne 2 ]
then
    echo "usage: ${0} 'companyName' [apiKey]"
    echo "apiKey: optional, authenticated requests have a higher search rate limit"
    exit 1
fi

companyName=$(echo ${1} | sed 's/ /+/g')

# use the api key if given, otherwise send unauthenticated requests
curlArgs=(-s)
if [ -n "${2}" ]
then
    curlArgs+=(-H "Authorization: Bearer ${2}")
fi

# if github returns an empty list of items, the search term did not match anything
searchUser=$(curl "${curlArgs[@]}" "https://api.github.com/search/users?q=${companyName}" | jq -r --arg name "${1}" 'if .items == null then "Error: \(.message)" elif (.items | length) == 0 then "No results found for: \($name)" else (.items[] | "\(.html_url) ; \(.type)") end' | sort)
searchRepos=$(curl "${curlArgs[@]}" "https://api.github.com/search/repositories?q=${companyName}" | jq -r --arg name "${1}" 'if .items == null then "Error: \(.message)" elif (.items | length) == 0 then "No results found for: \($name)" else (.items[] | "\(.created_at) ; \(.html_url) ; \(.description) ; \(.homepage)") end' | sort)
searchIssues=$(curl "${curlArgs[@]}" "https://api.github.com/search/issues?q=${companyName}" | jq -r --arg name "${1}" 'if .items == null then "Error: \(.message)" elif (.items | length) == 0 then "No results found for: \($name)" else (.items[] | "\(.created_at) ; \(.user .html_url) ; \(.html_url) ; \(.title))") end' | sort)

echo "Url ; Type "
echo "${searchUser}"
echo ""
echo "Repository created_at ; Url ; Description ; Homepage"
echo "${searchRepos}"
echo ""
echo "Issue Timestamp ; User ; Url ; Title"
echo "${searchIssues}"


