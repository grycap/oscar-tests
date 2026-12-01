*** Settings ***
Documentation       Regression for OSCAR PR 730 "synchronous HTTP mode": a service can
...    set synchronous.mode to http and run the image-native HTTP server instead of
...    the faas-supervisor script. Validates the API contract: script is no longer
...    required in http mode, http mode rejects interlink_node_name/expose/model_serving
...    and asynchronous input, unknown modes are rejected, and job invocation still
...    requires a script.
Resource            ${CURDIR}/../../${AUTHENTICATION_PROCESS}
Resource            ${CURDIR}/../../resources/service.resource
Resource            ${CURDIR}/../../resources/files.resource
Resource            ${CURDIR}/../../resources/api_call.resource

Library             RequestsLibrary
Library             Collections

Suite Setup         Run Keywords    Check Valid OIDC Token    AND    Assign Random Service Name    AND    Detect Serverless Backend
Suite Teardown      Delete Synchronous HTTP Service

*** Variables ***
${SERVICE_BASE}        robot-syn-http
${SERVICE_NAME}        ${EMPTY}
${CREATED}             ${FALSE}
${IS_KNATIVE}          ${FALSE}
${K8S_REJECT_MSG}      synchronous HTTP mode requires the Knative backend
${INCOMPATIBLE_MSG}    The service specification is not valid: synchronous.mode http is incompatible with interlink_node_name, expose and model_serving
${INPUT_REJECT_MSG}    The service specification is not valid: asynchronous input requires a script
${UNKNOWN_MODE_MSG}    The service specification is not valid: synchronous.mode must be script or http
${BIND_REJECT_MSG}     The service specification is not valid: Key: 'Service.Script' Error:Field validation for 'Script' failed on the 'required_unless' tag
${EXPOSED_SERVICE_FILE}    ${DATA_DIR}/expose_services/nginx_expose.yaml
${EXPOSED_SCRIPT_FILE}     ${DATA_DIR}/expose_services/nginxscript.sh
${EXPOSED_SERVICE_JSON}    ${DATA_DIR}/nginx_service_file.json

*** Test Cases ***
Create Synchronous HTTP Mode Service
    [Documentation]    A service with synchronous.mode http and no script is a valid spec.
    ${sync}=    Create Dictionary    mode=http
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    ${created}=    POST    url=${OSCAR_ENDPOINT}/system/services    data=${body}
    ...    headers=${HEADERS}    expected_status=ANY    verify=${SSL_VERIFY}
    ${reason}=    Classify Error Response    ${created}
    Log To Console    Create response classification: ${reason}
    IF    ${IS_KNATIVE}
        Should Be Equal As Integers    ${created.status_code}    201    Synchronous HTTP mode service creation failed
        Set Suite Variable    ${CREATED}    ${TRUE}
        ${read}=    GET    url=${OSCAR_ENDPOINT}/system/services/${SERVICE_NAME}
        ...    headers=${HEADERS}    expected_status=200    verify=${SSL_VERIFY}
        ${payload}=    Evaluate    json.loads($read.content)    modules=json
        Should Be Equal    ${payload}[synchronous][mode]    http    HTTP mode was not persisted on the service
    ELSE
        Should Be Equal As Integers    ${created.status_code}    400    HTTP mode create was accepted on a non-Knative backend
        Should Contain    ${created.text}    ${K8S_REJECT_MSG}
        Log To Console    Non-Knative deployment rejects HTTP mode, as expected: ${K8S_REJECT_MSG}
    END

Create Service Without Synchronous And Without Script Is Rejected At Bind
    [Documentation]    Without synchronous.mode http the faas-supervisor script is mandatory
    ...    and the spec must not even reach validation.
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    Submit Spec And Expect Rejection    ${body}    ${BIND_REJECT_MSG}

Create Service With Unknown Synchronous Mode Is Rejected
    [Documentation]    A script is included so the spec passes binding and reaches validation,
    ...    which only accepts an empty mode, script or http.
    ${sync}=    Create Dictionary    mode=gopher
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private    script=echo nope    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    Submit Spec And Expect Rejection    ${body}    ${UNKNOWN_MODE_MSG}

HTTP Mode With Interlink Node Is Rejected
    [Documentation]    http mode terminates the request chain in the image server, so it
    ...    cannot be combined with interlink_node_name.
    ${sync}=    Create Dictionary    mode=http
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private    interlink_node_name=fake-node    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    ${message}=    Set Variable If    ${IS_KNATIVE}    ${INCOMPATIBLE_MSG}    ${K8S_REJECT_MSG}
    Submit Spec And Expect Rejection    ${body}    ${message}

HTTP Mode With Exposed API Port Is Rejected
    [Documentation]    http mode cannot be combined with a nonzero expose.api_port.
    ${ports}=      Create List    ${8080}
    ${expose}=     Create Dictionary    api_port=${ports}
    ${sync}=       Create Dictionary    mode=http
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private    expose=${expose}    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    ${message}=    Set Variable If    ${IS_KNATIVE}    ${INCOMPATIBLE_MSG}    ${K8S_REJECT_MSG}
    Submit Spec And Expect Rejection    ${body}    ${message}

HTTP Mode With Model Serving Is Rejected
    [Documentation]    http mode cannot be combined with a model_serving configuration.
    ${inference}=    Create Dictionary    model_format=onnx    source=minio://model-bucket/model
    ${model_serving}=    Create Dictionary    inference=${inference}
    ${sync}=    Create Dictionary    mode=http
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private    model_serving=${model_serving}    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    ${message}=    Set Variable If    ${IS_KNATIVE}    ${INCOMPATIBLE_MSG}    ${K8S_REJECT_MSG}
    Submit Spec And Expect Rejection    ${body}    ${message}

HTTP Mode With Asynchronous Input And No Script Is Rejected
    [Documentation]    Asynchronous invocations are driven by the supervisor script, which
    ...    http mode does not run, so asynchronous input must be rejected.
    ${input}=    Create Dictionary    storage_provider=minio    path=${SERVICE_NAME}/input
    ${input_list}=      Create List    ${input}
    ${sync}=    Create Dictionary    mode=http
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private    input=${input_list}    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    ${message}=    Set Variable If    ${IS_KNATIVE}    ${INPUT_REJECT_MSG}    ${K8S_REJECT_MSG}
    Submit Spec And Expect Rejection    ${body}    ${message}

Update HTTP Mode Service With Incompatible Spec Is Rejected
    [Documentation]    The same incompatibility must hold when the spec goes through the
    ...    update endpoint, not only at creation.
    ${sync}=    Create Dictionary    mode=http
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.3    memory=256Mi    visibility=private    interlink_node_name=fake-node    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    ${message}=    Set Variable If    ${IS_KNATIVE}    ${INCOMPATIBLE_MSG}    ${K8S_REJECT_MSG}
    Submit Spec And Expect Rejection    ${body}    ${message}    method=PUT

Update HTTP Mode Service To Valid Spec Succeeds
    [Documentation]    Re-submitting a valid http mode spec must be accepted as an update.
    Skip If    not ${CREATED}    HTTP mode service could not be created on this backend
    ${sync}=    Create Dictionary    mode=http
    ${spec}=    Create Dictionary    name=${SERVICE_NAME}    image=ghcr.io/grycap/cowsay
    ...    cpu=0.5    memory=256Mi    visibility=private    synchronous=${sync}
    ${body}=    Evaluate    json.dumps($spec)    modules=json
    ${updated}=    PUT    url=${OSCAR_ENDPOINT}/system/services    data=${body}
    ...    headers=${HEADERS}    expected_status=ANY    verify=${SSL_VERIFY}
    Should Be Equal As Integers    ${updated.status_code}    204    Valid http mode update was rejected

Asynchronous Job On HTTP Mode Service Is Rejected
    [Documentation]    Jobs are asynchronous invocations; an http mode service has no
    ...    supervisor script to run, so POST /job must fail before any job is created.
    Skip If    not ${CREATED}    HTTP mode service could not be created on this backend
    ${invoked}=    POST With Defaults    url=${OSCAR_ENDPOINT}/job/${SERVICE_NAME}    data=${EMPTY}
    Log     ${invoked}      console=yes
    ${reason}=    Classify Error Response    ${invoked}
    Log To Console    Job invocation response classification: ${reason}
    Should Be Equal As Integers    ${invoked.status_code}    400    Job invocation was not rejected
    Should Contain    ${invoked.text}    asynchronous invocation requires a script

*** Keywords ***
Detect Serverless Backend
    [Documentation]    /system/info only carries serverless_backend on Knative deployments;
    ...    every other deployment runs the plain Kubernetes backend.
    ${info}=    GET    url=${OSCAR_ENDPOINT}/system/info    headers=${HEADERS}
    ...    expected_status=ANY    verify=${SSL_VERIFY}
    Should Be Equal As Integers    ${info.status_code}    200    Failed to read /system/info
    ${payload}=    Evaluate    json.loads($info.content)    modules=json
    ${backend}=    Evaluate    ($payload.get('serverless_backend') or {}).get('name', '')
    ${is_knative}=    Set Variable    '${backend}' == 'Knative'
    ${label}=    Evaluate    '${backend}' if '${backend}' else 'kubernetes'
    Set Suite Variable    ${IS_KNATIVE}    ${is_knative}
    Log To Console    Serverless backend: ${label}

Submit Spec And Expect Rejection
    [Documentation]    Sends the spec to the create/update endpoint and asserts a 400 carrying
    ...    the expected error text.
    [Arguments]    ${body}    ${message}    ${method}=POST
    ${response}=    Run Keyword    ${method}    url=${OSCAR_ENDPOINT}/system/services    data=${body}
    ...    headers=${HEADERS}    expected_status=ANY    verify=${SSL_VERIFY}
    ${reason}=    Classify Error Response    ${response}
    Log To Console    ${method} rejection classification: ${reason}
    Should Be Equal As Integers    ${response.status_code}    400    ${method} was not rejected with 400
    Should Contain    ${response.text}    ${message}

Get Service Token Headers
    [Documentation]    Builds a fresh Authorization dict with the service token for
    ...    /job, which only accepts Bearer credentials.
    ${response}=    GET    url=${OSCAR_ENDPOINT}/system/services/${SERVICE_NAME}
    ...    headers=${HEADERS}    expected_status=200    verify=${SSL_VERIFY}
    ${service_token}=    Evaluate    json.loads($response.content)['token']    modules=json
    RETURN    Create Dictionary    Authorization=Bearer ${service_token}    Content-Type=text/json    Accept=application/json

Delete Synchronous HTTP Service
    [Documentation]    Removes the service created by the first test and confirms the read-back 404.
    IF    ${CREATED}
        ${deleted}=    DELETE    url=${OSCAR_ENDPOINT}/system/services/${SERVICE_NAME}
        ...    headers=${HEADERS}    expected_status=ANY    verify=${SSL_VERIFY}
        Should Be Equal As Integers    ${deleted.status_code}    204    Test service deletion failed
        ${after}=    GET    url=${OSCAR_ENDPOINT}/system/services/${SERVICE_NAME}
        ...    headers=${HEADERS}    expected_status=ANY    verify=${SSL_VERIFY}
        Should Be Equal As Integers    ${after.status_code}    404    Test service remains after deletion
    ELSE
        Log To Console    No service was created on this deployment; nothing to clean up
    END

Wait For Service Ready
    [Documentation]    Polls the service endpoint until the service reports a ready state or the timeout expires.
    ${timeout}=    Set Variable If    '${LOCAL_TESTING}'=='True'    180s    210s
    ${interval}=   Set Variable    5s
    Wait Until Keyword Succeeds    ${timeout}    ${interval}    Service Should Be Ready


Service Should Be Ready
    [Documentation]    Asserts that the service status indicates readiness.
    ${response}=    GET With Defaults   url=${OSCAR_ENDPOINT}/system/services/${SERVICE_NAME}    expected_status=200
    ${payload}=    Evaluate    json.loads($response.content)    json
    ${status}=    Evaluate    (lambda d: d.get('status') if not isinstance(d.get('status'), dict) else d['status'].get('state') or d['status'].get('phase') or d['status'].get('condition'))(${payload})    json
    ${ready}=    Evaluate    str(${status}).lower() in ("ready","running","available","succeeded") or bool(${payload}.get('ready')) or bool(${payload}.get('token'))    json
    Should Be True    ${ready}    Service not ready yet (status=${status})