#!/bin/bash

if [ ${#} -ne 2 ]
then
    echo "usage: pathToCorpTraceOutDir [light/dark]"
    exit 1
fi

outDir="${1}"
theme="${2}"
tempCsv="/tmp/$(date +"%Y-%m-%d_%T")-visualize-all-results.csv"
tempInfo="/tmp/$(date +"%Y-%m-%d_%T")-visualize-domain-info.csv"
tempData="/tmp/$(date +"%Y-%m-%d_%T")-visualize-data.js"
resultFile="${outDir}/dnsx_get_coherent_domains/graph.html"

exeDir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pathToHtmlTemplate="${exeDir}/../templates/graph-template.html"

if [ "${theme}" != "light" ] && [ "${theme}" != "dark" ]
then
    echo "Theme must be light or dark"
    exit 1
fi

if [ ! -d "${outDir}/dnsx_get_coherent_domains" ]
then
    echo "${outDir}/dnsx_get_coherent_domains does not exists!"
    echo "Run: python3 corptrace.py -o ${outDir} -f ${outDir}/some-domains.txt -im dnsx -e"
    exit 1
fi

# collect csv results of all dnsx_get_coherent_domains runs
shopt -s nullglob
csvFiles=("${outDir}"/dnsx_get_coherent_domains/*/*)
shopt -u nullglob

if [ ${#csvFiles[@]} -eq 0 ]
then
    echo "No file found: ${outDir}/dnsx_get_coherent_domains/*/*"
    exit 1
fi

cat "${csvFiles[@]}" | grep -v "Hostname ; Whois Domain " | sort -u > "${tempCsv}"

# collect amount of subdomains, emails and SPF status for each rootdomain (format: rootdomain;subdomains;emails;spf)
cut -d ";" -f 1 "${tempCsv}" | sed 's/[[:space:]]//g' | sort -u | while read -r rootdomain
do
    # skip empty lines
    if [ -z "${rootdomain}" ]
    then
        continue
    fi

    # get amount of subdomains
    if [ ! -f "${outDir}/subdomains_${rootdomain}" ]
    then
        amountOfSubdomains="?"
    else
        amountOfSubdomains=$(cat "${outDir}/subdomains_${rootdomain}" | wc -l)
    fi

    # get amount of emails
    if [ ! -f "${outDir}/emails_${rootdomain}" ]
    then
        amountOfEmails="?"
    else
        amountOfEmails=$(cat "${outDir}/emails_${rootdomain}" | wc -l)
    fi

    # get SPF status
    if [ -f "${outDir}/spoofy/spoofy-${rootdomain}" ]
    then
        if grep -q "No SPF record found" "${outDir}/spoofy/spoofy-${rootdomain}"
        then
            spfStatus="Pwn"
        else
            spfStatus="Configured"
        fi
    else
        spfStatus="?"
    fi

    echo "${rootdomain};${amountOfSubdomains};${amountOfEmails};${spfStatus}"
done > "${tempInfo}"

# a relation exists, if another rootdomain has exactly the same value in the same column
# mx, ns, google adsense/analytics and social media columns can contain several values (each value is compared on its own)
jq -R -n -r --rawfile info "${tempInfo}" '
    # json keys of the csv columns 2-13
    ["Whois Domain", "Whois Ip", "Mailserver", "Nameserver", "ASN", "Effective Url",
     "Copyright", "Title", "Google Adsense", "Google Analytics", "Social Media", "Favicon"] as $keys

    # columns that contain space or comma separated values
    | ["Mailserver", "Nameserver", "Google Adsense", "Google Analytics", "Social Media"] as $multiValueKeys

    # amount of subdomains, emails and SPF status of each rootdomain
    | ($info | split("\n") | map(select(length > 0) | split(";")
        | {key: .[0], value: {Subdomains: .[1], Emails: .[2], SPF: .[3]}}) | from_entries) as $domainInfo

    # parse csv lines (skip empty lines) and trim values
    | [inputs | select(test("[^[:space:]]")) | split(";") | map(gsub("^\\s+|\\s+$"; ""))
        | . as $cols
        | {
            domain: $cols[0],
            values: ([range(0; $keys | length) | {key: $keys[.], value: ($cols[. + 1] // "")}] | from_entries)
          }
        # values used for comparison
        | .tokens = (.values | with_entries(
            .key as $k
            | .value |= (if . == "" then []
                         elif ($multiValueKeys | any(. == $k)) then [splits("[\\s,]+")] | map(select(. != ""))
                         else [.] end)))
      ] as $rows

    | [$rows[] | . as $row
        | ($domainInfo[$row.domain] // {Subdomains: "?", Emails: "?", SPF: "?"}) as $di
        | reduce $keys[] as $k (
            {Rootdomain: $row.domain, Subdomains: $di.Subdomains, Emails: $di.Emails, SPF: $di.SPF};
            . + {
                ($k): (if $row.values[$k] == "" then "?" else $row.values[$k] end),
                ($k + " relation"): [$rows[]
                    | select(.domain != $row.domain)
                    | select(any(.tokens[$k][]; IN($row.tokens[$k][])))
                    | .domain] | unique
            })
      ]

    # values are inserted as html by the template, prevent html injection by scraped values
    | walk(if type == "string" then gsub("<"; "&lt;") | gsub(">"; "&gt;") else . end)
    | "const data = " + tojson + ";"
' < "${tempCsv}" > "${tempData}"

# write html file: template part before the data placeholder (with theme), data, template part after the placeholder
placeholder='\/\*CORPTRACE_DATA\*\/'
sed "/${placeholder}/,\$d" "${pathToHtmlTemplate}" | sed "s/class=\"CORPTRACE_THEME\"/class=\"${theme}\"/" > "${resultFile}"
cat "${tempData}" >> "${resultFile}"
sed "1,/${placeholder}/d" "${pathToHtmlTemplate}" >> "${resultFile}"

# remove tempory files
rm -f "${tempCsv}" "${tempInfo}" "${tempData}"

