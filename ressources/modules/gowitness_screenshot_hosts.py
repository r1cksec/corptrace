#!/usr/bin/env python3

import ipaddress
import os
import shlex
import sqlite3
import subprocess
import sys

# ports that will be screenshotted for each host and the scheme used for each port
schemesAndPorts = [("http", 80), ("https", 443), ("http", 8080), ("https", 8443)]

# amount of pages gowitness loads in parallel
gowitnessThreads = "3"

# seconds gowitness waits for a page, so filtered ports do not block a thread for long
gowitnessTimeout = "20"

# amount of URLs passed to gowitness at once (scanned URLs are saved to a file after each chunk)
chunkSize = 30

# check amount of passed arguments
if (len(sys.argv) != 3):
    print("usage: {} fileHosts outputDirectory".format(sys.argv[0]))
    print("fileHosts: File containing domains or ip ranges (CIDR), one per line")
    print("Resolve domains using dnsx and screenshot each host on port 80, 443, 8080 and 8443 using gowitness.")
    print("All runs share one database and screenshot directory inside the parent directory of outputDirectory.")
    print("URLs that have been scanned and domains that could not be resolved in previous runs will be skipped.")
    print("To rescan those hosts delete the SQLite entry:")
    print("sqlite3 gowitness.sqlite3 \"DELETE FROM corptrace_scanned WHERE target LIKE '%domainOrIp%'\"")
    sys.exit(1)

fileHosts = sys.argv[1]
outputDir = os.path.abspath(sys.argv[2])

# database and screenshots are shared by all runs of this module
sharedDir = os.path.dirname(outputDir)
pathToDatabase = sharedDir + "/gowitness.sqlite3"
pathToScreenshots = sharedDir + "/screenshots"
pathToUrls = outputDir + "/urls.txt"

os.makedirs(outputDir, exist_ok=True)


"""Return a connection to the shared database.
The table corptrace_scanned stores scanned URLs (status 'scanned') and domains that could not be resolved (status 'unresolvable'),
"""
def openDatabase():
    connection = sqlite3.connect(pathToDatabase)
    connection.execute("CREATE TABLE IF NOT EXISTS corptrace_scanned (target TEXT PRIMARY KEY, status TEXT)")
    connection.commit()
    return connection


"""Return a set containing all targets of corptrace_scanned with the given status.

status = 'scanned' or 'unresolvable'
"""
def getTargets(connection, status):
    rows = connection.execute("SELECT target FROM corptrace_scanned WHERE status = ?", (status,))
    return {row[0] for row in rows}


"""Store the given targets with the given status in corptrace_scanned.

targets = URLs or domains
status = 'scanned' or 'unresolvable'
"""
def addTargets(connection, targets, status):
    connection.executemany("INSERT OR IGNORE INTO corptrace_scanned (target, status) VALUES (?, ?)",
                           [(target, status) for target in targets])
    connection.commit()


"""Return a set containing all URLs that have a screenshot inside the database.
"""
def getScreenshottedUrls(connection):
    try:
        rows = connection.execute("SELECT url FROM results WHERE filename IS NOT NULL AND filename != ''")
        return {row[0] for row in rows}

    # table does not exist if gowitness has not written any result yet
    except sqlite3.OperationalError:
        return set()


# split input into domains and ip addresses
domains = set()
ipAddresses = set()

with open(fileHosts, "r", encoding="utf-8") as file:
    for line in file:
        entry = line.strip()

        if (entry == ""):
            continue

        try:
            network = ipaddress.ip_network(entry, strict=False)

        except ValueError:
            domains.add(entry.lower())
            continue

        # hosts() excludes network and broadcast address, keep all addresses of /31 and /32
        if (network.num_addresses <= 2):
            ipAddresses.update(network)
        else:
            ipAddresses.update(network.hosts())

connection = openDatabase()

# skip domains that could not be resolved in previous runs
unresolvableBefore = domains & getTargets(connection, "unresolvable")
domainsToResolve = domains - unresolvableBefore

# keep only resolvable domains (dnsx prints each domain that resolves)
resolvableDomains = set()

if (domainsToResolve):
    dnsxResult = subprocess.run(
        ["dnsx", "-silent",
         "-t", "25",
         "-rl", "100"],
        input="\n".join(domainsToResolve),
        capture_output=True, text=True)

    if (dnsxResult.returncode != 0):
        print("Error running dnsx:")
        print(dnsxResult.stderr)
        sys.exit(1)

    for line in dnsxResult.stdout.splitlines():
        if (line.strip() != ""):
            resolvableDomains.add(line.strip().lower())

    addTargets(connection, domainsToResolve - resolvableDomains, "unresolvable")

# create URLs for each host and port
allHosts = sorted(resolvableDomains)

for ip in sorted(ipAddresses):
    if (ip.version == 6):
        allHosts.append("[" + str(ip) + "]")
    else:
        allHosts.append(str(ip))

allUrls = []

for host in allHosts:
    for scheme, port in schemesAndPorts:
        allUrls.append(scheme + "://" + host + ":" + str(port))

# skip URLs that have been scanned in previous runs (with or without response)
scannedBefore = getTargets(connection, "scanned")
newUrls = [url for url in allUrls if url not in scannedBefore]

print("Domains: " + str(len(domains))
      + " (unresolvable in previous runs: " + str(len(unresolvableBefore))
      + ", resolvable: " + str(len(resolvableDomains)) + ")")
print("IP addresses: " + str(len(ipAddresses)))
print("URLs: " + str(len(allUrls)) + " (scanned in previous runs: " + str(len(allUrls) - len(newUrls)) + ")")
print("Database: " + pathToDatabase)
print("Screenshots: " + pathToScreenshots)

# command to view the screenshots, printed at the end of the output
serverCommand = "Start gowitness server (http://127.0.0.1:7171):\ngowitness report server --db-uri " + shlex.quote("sqlite://" + pathToDatabase) + " --screenshot-path " + shlex.quote(pathToScreenshots)

# print domains that could not be resolved (in this or previous runs)
unresolvableDomains = sorted(domains - resolvableDomains)

if (unresolvableDomains):
    print("")
    print("Unresolvable domains:")

    for domain in unresolvableDomains:
        print(domain)

# write output before scanning, so it can be followed while the module is running
sys.stdout.flush()

if (not newUrls):
    print("")
    print("No new URLs to scan")
    print("")
    print(serverCommand)
    sys.exit(0)

# URLs contain scheme and port, so gowitness uses them as they are
for start in range(0, len(newUrls), chunkSize):
    chunk = newUrls[start:start + chunkSize]

    with open(pathToUrls, "w", encoding="utf-8") as file:
        file.write("\n".join(chunk) + "\n")

    gowitnessResult = subprocess.run(["gowitness", "scan", "file",
                                      "-f", pathToUrls,
                                      "-s", pathToScreenshots,
                                      "-t", gowitnessThreads,
                                      "-T", gowitnessTimeout,
                                      "--write-db",
                                      "--write-db-uri", "sqlite://" + pathToDatabase],
                                     stdout=subprocess.DEVNULL,
                                     stderr=subprocess.PIPE,
                                     text=True)

    if (gowitnessResult.returncode != 0):
        print("Error running gowitness:")
        print(gowitnessResult.stderr)
        sys.exit(1)

    addTargets(connection, chunk, "scanned")

    scannedUrls = min(start + chunkSize, len(newUrls))
    print("Progress: " + str(scannedUrls) + "/" + str(len(newUrls)) + " URLs scanned", flush=True)

# print URLs that have been screenshotted during this run
screenshottedNow = getScreenshottedUrls(connection)
connection.close()

print("")
print("New screenshots:")

for url in newUrls:
    if (url in screenshottedNow):
        print(url)

# print URLs of IP addresses that have been scanned during this run without screenshot
ipHosts = set(allHosts) - resolvableDomains

print("")
print("IP addresses without response (closed or filtered port):")

for url in newUrls:
    host = url.split("://")[1].rsplit(":", 1)[0]

    if (host in ipHosts and url not in screenshottedNow):
        print(url)

print("")
print(serverCommand)

