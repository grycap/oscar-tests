*** Settings ***
Documentation       Tests for the OSCAR API /system/secrets endpoints (current user's service environment secrets).

Library             Collections
Resource            ${CURDIR}/../../${AUTHENTICATION_PROCESS}
Resource            ${CURDIR}/../../resources/api_call.resource
Resource            ${CURDIR}/../../resources/files.resource
Resource            ${CURDIR}/../../resources/service.resource

Suite Setup         Run Keywords    Check Valid OIDC Token    AND    Assign Random String    AND    Assign Secrets Test Keys    AND    Assign Secret Ref Service Name

Suite Teardown      Run Keywords    Cleanup Secret Ref Service    AND    Clean Test Artifacts    ${ARTIFACTS_DIR}/secrets-ref-service.json


*** Variables ***
# Base name for the service created by the reference test; the suite setup
# appends a random suffix so runs do not collide with each other.
${REF_SERVICE_BASE}     robot-secret-ref
${REF_SERVICE_NAME}     ${REF_SERVICE_BASE}
# Environment variable through which the created service references the user secret.
${REF_ENV_NAME}         ROBOT_REF_SECRET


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

OSCAR Create Service With User Secret Reference
    [Documentation]    Create a service whose environment references the user's global secret
    ...    with the `{{oscar.KEY}}` placeholder. The manager resolves the placeholder against the
    ...    user's secret, stores the real value in the service's Kubernetes secret and returns 201;
    ...    afterward the owner GET of the service returns the resolved value. Works with both
    ...    Keycloak OIDC and local Basic auth (single user).
    [Tags]    create    service    secret
    Update User Secret To Value    ${REF_SECRET_KEY}    ${REF_SECRET_VALUE}
    Create Secret Ref Service File
    ${body}=    Get File    ${ARTIFACTS_DIR}/secrets-ref-service.json
    ${response}=    POST With Defaults    url=${OSCAR_ENDPOINT}/system/services    data=${body}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    201
    Service Secret Should Be Resolved    ${REF_SERVICE_NAME}


*** Keywords ***
Assign Secrets Test Keys
    [Documentation]    Generate the random-based secret key names used across the suite.
    Set Suite Variable    ${SECRET_KEY_A}    robot-k1-${RANDOM_STRING}
    Set Suite Variable    ${SECRET_KEY_B}    robot-k2-${RANDOM_STRING}
    Set Suite Variable    ${REF_SECRET_KEY}    robot_ref_${RANDOM_STRING}
    Set Suite Variable    ${REF_SECRET_VALUE}    robot-ref-value-${RANDOM_STRING}

Assign Secret Ref Service Name
    [Documentation]    Generate the random name of the service used by the reference test.
    ${service_name}=    Generate Random Service Name    ${REF_SERVICE_BASE}
    Set Suite Variable    ${REF_SERVICE_NAME}    ${service_name}

Create Secret Ref Service File
    [Documentation]    Build the service file that references the user secret: a copy of the
    ...    cowsay template with the VO and script set and an `environment.secrets` block that
    ...    holds the `{{oscar.KEY}}` reference to the user's global secret key.
    ${service_content}=    Get File    ${DATA_DIR}/00-cowsay.yaml
    ${service_content}=    Set Service File VO    ${service_content}
    ${script_content}=    Get File    ${DATA_DIR}/00-cowsay-script.sh
    ${service_content}=    Set Service File Script    ${service_content}    ${script_content}
    ${secrets}=    Create Dictionary    ${REF_ENV_NAME}={{oscar.${REF_SECRET_KEY}}}
    ${environment}=    Create Dictionary    secrets=${secrets}
    Set To Dictionary    ${service_content}[functions][oscar][0][robot-oscar-cluster]    name=${REF_SERVICE_NAME}
    Set To Dictionary    ${service_content}[functions][oscar][0][robot-oscar-cluster]    environment=${environment}
    ${cluster}=    Set Variable    ${service_content}[functions][oscar][0][robot-oscar-cluster]
    ${service_body}=    Evaluate    json.dumps(${cluster})    json
    Create File    ${ARTIFACTS_DIR}/secrets-ref-service.json    ${service_body}

Service Secret Should Be Resolved
    [Documentation]    The owner GET of the created service returns the environment secrets with
    ...    the `{{oscar.KEY}}` placeholder replaced by the value stored in the user's secret.
    [Arguments]    ${service_name}
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/services/${service_name}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    200
    ${service}=    Evaluate    json.loads($response.content)    json
    ${environment}=    Get From Dictionary    ${service}    environment
    ${secrets}=    Get From Dictionary    ${environment}    secrets
    ${value}=    Get From Dictionary    ${secrets}    ${REF_ENV_NAME}
    Should Be Equal As Strings    ${value}    ${REF_SECRET_VALUE}

Cleanup Secret Ref Service
    [Documentation]    Best-effort deletion of the reference service; any error is ignored so the
    ...    teardown stays robust if the service was never created.
    ${response}=    Run Keyword And Ignore Error    DELETE With Defaults    url=${OSCAR_ENDPOINT}/system/services/${REF_SERVICE_NAME}    expected_status=ANY
    Log    Cleanup secret reference service: ${response}

Update User Secret To Value
    [Documentation]    Merge a single key/value pair into the current user's secret.
    [Arguments]    ${key}    ${value}
    ${body}=    Create Dictionary    ${key}=${value}
    ${data}=    Evaluate    json.dumps(${body})    json
    ${response}=    PUT With Defaults    url=${OSCAR_ENDPOINT}/system/secrets    data=${data}
    Should Be Equal As Strings    ${response.status_code}    204
