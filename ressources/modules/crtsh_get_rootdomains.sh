#!/bin/bash

if [ ${#} -ne 1 ]
then
    echo "usage: crtsh_get_rootdomains 'companyName'"
    echo "Run curl command and retreive domains linked to the specified company name from crt.sh"
    exit
fi

urlEncodedInput=$(echo ${1} | sed -e 's/ /%20/g' -e 's/:/%3A/g' -e 's/\//%2F/g' -e 's/?/%3F/g' -e 's/=/%3D/g' -e 's/&/%26/g')

# crt.sh often responds with 502 Bad Gateway, so retry a second time in that case
for attempt in 1 2
do
    response=$(curl -s -w '\n%{http_code}' "https://crt.sh/?q=${urlEncodedInput}&output=json")
    statusCode=$(echo "${response}" | tail -n 1)

    if [ "${statusCode}" != "502" ]
    then
        break
    fi

    sleep 5
done

echo "${response}" \
| sed '$d' \
| jq -r '.[] | .common_name, .name_value' \
| grep -iE '([[:alnum:]_.-]\.)+[A-Za-z]{2,6}$' \
| grep -v '@' \
| awk -F '.' '{print $(NF-1) "." $NF}' \
| tr '[:upper:]' '[:lower:]' \
| sort -u

