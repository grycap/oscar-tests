*** Settings ***
Documentation       Tests for the OSCAR API /system/secrets endpoints (current user's service environment secrets).

Library             Collections
Resource            ${CURDIR}/../../${AUTHENTICATION_PROCESS}
Resource            ${CURDIR}/../../resources/api_call.resource
Resource            ${CURDIR}/../../resources/service.resource

Suite Setup         Run Keywords    Check Valid OIDC Token    AND    Assign Random String    AND    Assign Secrets Test Keys


*** Test Cases ***
OSCAR Update User Secrets
    [Documentation]    Merge two new secret keys into the current user's secret.
    [Tags]    update    secret
    ${body}=    Create Dictionary    ${SECRET_KEY_A}=robot-value-a    ${SECRET_KEY_B}=robot-value-b
    ${data}=    Evaluate    json.dumps(${body})    json
    ${response}=    PUT With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    data=${data}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    204

OSCAR Get User Secret Key
    [Documentation]    Get the value of a specific key stored in the current user's secret.
    [Tags]    get    secret
    Update User Secret To Value    ${SECRET_KEY_A}    robot-value-get
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/secrets?key=${SECRET_KEY_A}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    200
    Should Be Equal As Strings    ${response.content}    robot-value-get

OSCAR Get Missing User Secret Key
    [Documentation]    Requesting a key that does not exist in the user's secret returns 404.
    [Tags]    get    secret
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/secrets?key=robot-missing-${RANDOM_STRING}    expected_status=ANY
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    404

OSCAR Get User Secrets Without Parameters
    [Documentation]    Get the user's secret without any `key` or `list` parameter returns 404.
    [Tags]    get    secret
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    expected_status=ANY
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    404

OSCAR List User Secret Keys
    [Documentation]    List the keys of the current user's secret with `list=true`.
    [Tags]    get    secret
    Update User Secret To Value    ${SECRET_KEY_B}    robot-value-list
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/secrets?list=true
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    200
    ${keys}=    Evaluate    json.loads($response.content)    json
    Should Be True    isinstance($keys, list)    Response must be a JSON array of key names
    List Should Contain Value    ${keys}    ${SECRET_KEY_A}
    List Should Contain Value    ${keys}    ${SECRET_KEY_B}

OSCAR Update User Secret Overwrites Value
    [Documentation]    Update an existing key and verify the new value is stored.
    [Tags]    update    secret
    Update User Secret To Value    ${SECRET_KEY_B}    robot-old-value
    Update User Secret To Value    ${SECRET_KEY_B}    robot-new-value
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/secrets?key=${SECRET_KEY_B}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    200
    Should Be Equal As Strings    ${response.content}    robot-new-value

OSCAR Put Empty Secrets Object
    [Documentation]    Update the user's secret with an empty JSON object returns 400.
    [Tags]    update    secret
    ${response}=    PUT With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    data={}    expected_status=ANY
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    400

OSCAR Put Invalid Secrets JSON
    [Documentation]    Update the user's secret with an invalid JSON body returns 400.
    [Tags]    update    secret
    ${response}=    PUT With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    data={ invalid json    expected_status=ANY
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    400

OSCAR Put Reserved Secret Key
    [Documentation]    Reserved keys cannot be modified through PUT /system/secrets.
    [Tags]    update    secret
    FOR    ${key}    IN    refresh_token    accessKey    secretKey    oidc_uid
        ${body}=    Create Dictionary    ${key}=robot-reserved
        ${data}=    Evaluate    json.dumps(${body})    json
        ${response}=    PUT With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    data=${data}    expected_status=ANY
        Log    ${response.content}
        Should Be Equal As Strings    ${response.status_code}    400
        Should Contain    ${response.content}    reserved
    END

OSCAR Read Other User Secret Should Fail
    [Documentation]    The second user cannot read the first user's secrets: user secrets are per user.
    [Tags]    other-user    secret
    [Setup]    Run Keyword If    '${LOCAL_TESTING}'=='True'    Skip    Second-user tests require two OIDC users; in local Basic auth all requests use the same user.
    Checks Valids OIDC Token
    ${body}=    Create Dictionary    ${SECRET_KEY_A}=owned-by-first-user
    ${data}=    Evaluate    json.dumps(${body})    json
    ${response}=    PUT With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    data=${data}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    204
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/secrets?key=${SECRET_KEY_A}    expected_status=ANY    headers=${HEADERS2}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    404


*** Keywords ***
Assign Secrets Test Keys
    [Documentation]    Generate the random-based secret key names used across the suite.
    Set Suite Variable    ${SECRET_KEY_A}    robot-k1-${RANDOM_STRING}
    Set Suite Variable    ${SECRET_KEY_B}    robot-k2-${RANDOM_STRING}

Update User Secret To Value
    [Documentation]    Merge a single key/value pair into the current user's secret.
    [Arguments]    ${key}    ${value}
    ${body}=    Create Dictionary    ${key}=${value}
    ${data}=    Evaluate    json.dumps(${body})    json
    ${response}=    PUT With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    data=${data}
    Should Be Equal As Strings    ${response.status_code}    204
