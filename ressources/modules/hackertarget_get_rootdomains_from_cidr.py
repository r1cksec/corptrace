#!/usr/bin/env python3

import ipaddress
import sys
import time
import urllib.parse
import urllib.request

# check amount of passed arguments
if (len(sys.argv) != 2):
    print("usage: {} ipRange".format(sys.argv[0]))
    print("Run reverse IP lookup on hackertarget.com, ranges bigger than /24 are split into multiple /24 requests")
    sys.exit(1)

try:
    network = ipaddress.ip_network(sys.argv[1], strict=False)
except ValueError as e:
    print(e)
    sys.exit(1)

# the api only allows ranges up to /24
if (network.version == 4 and network.prefixlen < 24):
    allRanges = list(network.subnets(new_prefix=24))
else:
    allRanges = [sys.argv[1]]

for counter, currRange in enumerate(allRanges):
    # wait between requests
    if (counter > 0):
        time.sleep(2)

    url = "https://api.hackertarget.com/reverseiplookup/?q=" + urllib.parse.quote(str(currRange))

    try:
        with urllib.request.urlopen(url, timeout=60) as response:
            print(response.read().decode("utf-8", errors="replace").strip())

    except Exception as e:
        print(str(currRange) + ": " + str(e))
