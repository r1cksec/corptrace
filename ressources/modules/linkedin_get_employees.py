#!/usr/bin/env python3

from selenium.webdriver.common.by import By
from selenium.webdriver.common.keys import Keys
from selenium.webdriver.support.ui import WebDriverWait
from selenium.webdriver.support import expected_conditions as EC
from selenium.common.exceptions import StaleElementReferenceException
import sys
import os
import random
import re
import time

# check amount of passed arguments
if (len(sys.argv) != 4):
    print("usage: {} companyName email password".format(sys.argv[0]))
    print("Visit linkedin.com and extract all employees")
    sys.exit(1)

# get absolute path to current directory
currentPosition =  os.path.realpath(__file__)
dn = os.path.dirname(currentPosition)

# initiate gecko webdriver
with open(dn + "/initiate_webdriver", "rb") as sourceFile:
    code = sourceFile.read()
exec(code)

logoutUrl = "https://www.linkedin.com/m/logout/"

def logoutAndExit(message):
    print(message)
    try:
        driver.get(logoutUrl)
        time.sleep(3)
    except:
        pass
    driver.close()
    sys.exit(1)

# browse to linkedin
company = sys.argv[1]
email = sys.argv[2]
password = sys.argv[3]
driver.get("https://www.linkedin.com/login")

# click allow cookies
try:
    accept_btn = WebDriverWait(driver, 10).until(EC.element_to_be_clickable((By.CSS_SELECTOR, 'button[action-type="ACCEPT"]')))
    accept_btn.click()
except:
    pass

# wait until one copy of the element is visible (input ids are generated and the form exists twice)
def visibleElement(selector, timeout):
    return WebDriverWait(driver, timeout, ignored_exceptions=[StaleElementReferenceException]).until(lambda d: [e for e in d.find_elements(By.CSS_SELECTOR, selector) if e.is_displayed()])[0]

# login
userForm = visibleElement('input[type="email"]', 10)
userForm.send_keys(email)
time.sleep(1)

# if the password field is not shown yet, submit the email first
try:
    pwForm = visibleElement('input[type="password"]', 5)
except:
    userForm.send_keys(Keys.RETURN)
    pwForm = visibleElement('input[type="password"]', 10)

pwForm.send_keys(password)
time.sleep(1)
pwForm.send_keys(Keys.RETURN)

# wait for login to complete
time.sleep(5)

# linkedin may ask for a captcha or verification code, which can not be solved in headless mode
if ("checkpoint" in driver.current_url) or ("/login" in driver.current_url):
    logoutAndExit("Login failed or LinkedIn requested a security verification (" + driver.current_url + ")")

# search for company name using the search box
searchBox = visibleElement('input[data-testid="typeahead-input"]', 30)
time.sleep(2)
searchBox.click()
time.sleep(1)
searchBox.send_keys(company)
time.sleep(2)
searchBox.send_keys(Keys.RETURN)

# wait for search results to load
time.sleep(5)

# from here on only explicit waits are used, so lookups of optional elements do not block
driver.implicitly_wait(0)

companyResultXpath = '//a[contains(@href, "/company/")][.//*[@role="listitem"]]'

# switch to company results by clicking the Companies filter (a checkbox with a label)
try:
    companyFilter = WebDriverWait(driver, 30).until(EC.presence_of_element_located((By.CSS_SELECTOR, 'input[aria-label="Filter by Companies"]')))
    time.sleep(2)
    try:
        driver.find_element(By.CSS_SELECTOR, 'label[for="' + companyFilter.get_attribute("id") + '"]').click()
    except:
        driver.execute_script("arguments[0].click();", companyFilter)

    # wait for company results to load
    WebDriverWait(driver, 30).until(lambda d: "/search/results/companies/" in d.current_url)
    WebDriverWait(driver, 30).until(lambda d: d.find_elements(By.XPATH, companyResultXpath))
    time.sleep(5)
except Exception as e:
    print(e)
    logoutAndExit("Error while searching for company profile using " + company + " (" + driver.current_url + ")")

# collect company pages of the first result page
companyUrls = []
for result in driver.find_elements(By.XPATH, companyResultXpath):
    companyUrl = result.get_attribute("href").split("?")[0]
    if companyUrl not in companyUrls:
        companyUrls.append(companyUrl)

# return the profile links of all people listed on the current result page
def peopleLinks():
    links = []
    for item in driver.find_elements(By.CSS_SELECTOR, '[role="listitem"]'):
        itemLinks = item.find_elements(By.CSS_SELECTOR, 'a[href*="/in/"]')
        if itemLinks:
            links.append(itemLinks[0])
    return links

# scroll through the results like a human: each result into view with a random pause, ending at the pagination
def humanScroll():
    targets = peopleLinks() + driver.find_elements(By.CSS_SELECTOR, 'button[data-testid^="pagination-controls-next-button"]')
    for target in targets:
        try:
            driver.execute_script("arguments[0].scrollIntoView({behavior: 'smooth', block: 'center'});", target)
        except StaleElementReferenceException:
            pass
        time.sleep(random.uniform(0.5, 1.5))

print("Company ; Firstname ; Lastname ; Position ; Location ; Url")

for companyUrl in companyUrls:
    companyName = companyUrl.rstrip("/").split("/")[-1]

    # open the people page of the company and read the company ID from its "currentCompany" search parameter
    step = "get company ID"
    try:
        driver.get(companyUrl.rstrip("/") + "/people/")
        time.sleep(5)
        companyId = WebDriverWait(driver, 30).until(lambda d: re.search(r'currentCompany=%5B%22([0-9]+)%22%5D', d.page_source)).group(1)
        time.sleep(2)

        # open the people search of the company directly
        step = "wait for people search results"
        driver.get("https://www.linkedin.com/search/results/people/?origin=COMPANY_PAGE_CANNED_SEARCH&currentCompany=%5B%22" + companyId + "%22%5D")
        WebDriverWait(driver, 30, ignored_exceptions=[StaleElementReferenceException]).until(lambda d: peopleLinks())
        time.sleep(5)
    except Exception as e:
        print(companyName + " ; No people found (step: " + step + ", url: " + driver.current_url + ", error: " + type(e).__name__ + ")")
        continue

    # extract people of each result page until no next page is left
    while True:
        humanScroll()

        for profileLink in peopleLinks():
            try:
                nameSpan = profileLink.find_element(By.CSS_SELECTOR, 'p span[role="link"]')
                nameParts = nameSpan.text.strip().split("\n")[0].split()
                # remove leading titles like Dr.
                while len(nameParts) > 1 and ((nameParts[0].endswith(".") and len(nameParts[0]) > 2) or nameParts[0].lower() in ("dr", "prof")):
                    nameParts.pop(0)
                firstname = nameParts[0].lower()
                lastname = " ".join(nameParts[1:]).lower()
                nameParagraph = nameSpan.find_element(By.XPATH, "./ancestor::p[1]")
            except:
                firstname = "FirstnameError"
                lastname = "LastnameError"
                nameParagraph = None

            # position and location are shown in the divs following the name
            try:
                position = nameParagraph.find_element(By.XPATH, "./following-sibling::div[1]//p").text.strip().replace("\n", " ")
            except:
                position = "Unknown"

            try:
                location = nameParagraph.find_element(By.XPATH, "./following-sibling::div[2]//p").text.strip().replace("\n", " ")
            except:
                location = "Unknown"

            profilePage = profileLink.get_attribute("href").split("?")[0]
            print(companyName + " ; " + firstname + " ; " + lastname + " ; " + position + " ; " + location + " ; " + profilePage)

        # click Next if available and wait until the next page is loaded
        nextButtons = [b for b in driver.find_elements(By.CSS_SELECTOR, 'button[data-testid="pagination-controls-next-button-visible"]') if b.is_displayed() and b.is_enabled()]
        if not nextButtons:
            break

        firstProfile = peopleLinks()[0].get_attribute("href")
        time.sleep(3)
        nextButtons[0].click()

        try:
            WebDriverWait(driver, 30, ignored_exceptions=[StaleElementReferenceException]).until(lambda d: peopleLinks() and peopleLinks()[0].get_attribute("href") != firstProfile)
            time.sleep(5)
        except:
            break

time.sleep(1)
driver.get(logoutUrl)
time.sleep(3)
driver.close()


