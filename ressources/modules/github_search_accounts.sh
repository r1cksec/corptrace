#!/bin/bash

if [ ${#} -ne 1 ]
then
    echo "usage: ${0} 'companyName'"
    exit 1
fi

companyName=$(echo ${1} | sed 's/ /+/g')

# if github returns an empty list of items, the search term did not match anything
searchUser=$(curl -s "https://api.github.com/search/users?q=${companyName}" | jq -r --arg name "${1}" 'if .items == null then "Error: \(.message)" elif (.items | length) == 0 then "No results found for: \($name)" else (.items[] | "\(.html_url) ; \(.type)") end' | sort)
searchRepos=$(curl -s "https://api.github.com/search/repositories?q=${companyName}" | jq -r --arg name "${1}" 'if .items == null then "Error: \(.message)" elif (.items | length) == 0 then "No results found for: \($name)" else (.items[] | "\(.created_at) ; \(.html_url) ; \(.description) ; \(.homepage)") end' | sort)
searchIssues=$(curl -s "https://api.github.com/search/issues?q=${companyName}" | jq -r --arg name "${1}" 'if .items == null then "Error: \(.message)" elif (.items | length) == 0 then "No results found for: \($name)" else (.items[] | "\(.created_at) ; \(.user .html_url) ; \(.html_url) ; \(.title))") end' | sort)

echo "Url ; Type "
echo "${searchUser}"
echo ""
echo "Repository created_at ; Url ; Description ; Homepage"
echo "${searchRepos}"
echo ""
echo "Issue Timestamp ; User ; Url ; Title"
echo "${searchIssues}"

