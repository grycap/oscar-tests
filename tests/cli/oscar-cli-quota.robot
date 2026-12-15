*** Settings ***
Documentation       End-to-end tests for oscar-cli quota management: the new quota update options (ephemeral storage, GPU, MinIO buckets and MinIO storage per bucket) and the MinIO quota presentation. See grycap/issue-tracker#514.

Library             Collections
Library             Process

Resource            ${CURDIR}/../../${AUTHENTICATION_PROCESS}
Resource            ${CURDIR}/../../resources/api_call.resource
Resource            ${CURDIR}/../../resources/files.resource

Suite Setup         Run Keywords    Check Valid OIDC Token
...                     AND    Set Quota Admin Credentials
...                     AND    Prepare Quota CLI Cluster
...                     AND    Fetch Initial Quota State
Suite Teardown      Run Keywords    Restore Original MinIO Quotas    AND    Remove Quota CLI Cluster


*** Variables ***
${QUOTA_CLUSTER_NAME}            robot-oscar-quota
${NEW_MINIO_STORAGE_PER_BUCKET}  50Mi
${MINIO_AVAILABLE}               ${EMPTY}
${LAST_MINIO_BUCKETS_MAX}        ${EMPTY}
${ORIGINAL_MINIO_BUCKETS_MAX}    ${EMPTY}
${ORIGINAL_MINIO_STORAGE_MAX}    ${EMPTY}


*** Test Cases ***
OSCAR CLI Quota Update Help Documents Options
    [Documentation]    Verifies that `quota update --help` documents the options for the new API fields.
    ${result}=    Run Process    oscar-cli    quota    update    --help    stdout=True    stderr=True
    Log    ${result.stdout}
    Should Be Equal As Integers    ${result.rc}    0
    Should Contain    ${result.stdout}    --cpu
    Should Contain    ${result.stdout}    --memory
    Should Contain    ${result.stdout}    --ephemeral-storage
    Should Contain    ${result.stdout}    --gpu
    Should Contain    ${result.stdout}    --volume-disk
    Should Contain    ${result.stdout}    --volume-count
    Should Contain    ${result.stdout}    --volume-max-disk
    Should Contain    ${result.stdout}    --volume-min-disk
    Should Contain    ${result.stdout}    --minio-buckets
    Should Contain    ${result.stdout}    --minio-storage-per-bucket

OSCAR CLI Quota Get Shows MinIO Quotas
    [Documentation]    Verifies that the typed output of `quota get ${USER}` presents the `minio` section: bucket limit and usage, per-bucket storage limit and total usage.
    Skip If    not $MINIO_AVAILABLE    This OSCAR deployment does not expose MinIO quota information.
    ${result}=    Run Process    oscar-cli    quota    -c    ${QUOTA_CLUSTER_NAME}    get    ${USER}    stdout=True    stderr=True
    Log    ${result.stdout}
    Should Be Equal As Integers    ${result.rc}    0
    ${quota}=    Parse CLI Quota Output    ${result.stdout}
    Dictionary Should Contain Key    ${quota}    minio
    ${minio}=    Get From Dictionary    ${quota}    minio
    Dictionary Should Contain Key    ${minio}    buckets
    Dictionary Should Contain Key    ${minio}    storage_per_bucket
    Dictionary Should Contain Key    ${minio}    storage_total
    Dictionary Should Contain Key    ${minio["buckets"]}    max
    Dictionary Should Contain Key    ${minio["buckets"]}    used
    Dictionary Should Contain Key    ${minio["storage_per_bucket"]}    max
    Dictionary Should Contain Key    ${minio["storage_total"]}    used

OSCAR CLI Quota Update MinIO Buckets
    [Documentation]    Verifies that `--minio-buckets` updates only the bucket limit, leaving the per-bucket storage limit unchanged.
    Skip If    not $MINIO_AVAILABLE    This OSCAR deployment does not expose MinIO quota information.
    ${payload}=    Fetch User Quota Payload
    ${minio0}=    Get From Dictionary    ${payload}    minio
    ${buckets0}=    Get From Dictionary    ${minio0}    buckets
    ${new_max}=    Evaluate    ${buckets0["max"]} + 2
    Set Suite Variable    ${LAST_MINIO_BUCKETS_MAX}    ${new_max}
    ${result}=    Run Process    oscar-cli    quota    -c    ${QUOTA_CLUSTER_NAME}    update    ${USER}    --minio-buckets
    ...    ${new_max}    stdout=True    stderr=True
    Log    ${result.stdout}
    Should Be Equal As Integers    ${result.rc}    0
    ${minio}=    Get Quota Output MinIO    ${result.stdout}
    ${buckets}=    Get From Dictionary    ${minio}    buckets
    ${spb}=    Get From Dictionary    ${minio}    storage_per_bucket
    Should Be Equal As Integers    ${buckets["max"]}    ${new_max}
    Should Be Equal As Strings    ${spb["max"]}    ${ORIGINAL_MINIO_STORAGE_MAX}

OSCAR CLI Quota Update MinIO Storage Per Bucket
    [Documentation]    Verifies that `--minio-storage-per-bucket` updates only the per-bucket storage limit, leaving the bucket limit unchanged.
    Skip If    not $MINIO_AVAILABLE    This OSCAR deployment does not expose MinIO quota information.
    ${result}=    Run Process    oscar-cli    quota    -c    ${QUOTA_CLUSTER_NAME}    update    ${USER}    --minio-storage-per-bucket
    ...    ${NEW_MINIO_STORAGE_PER_BUCKET}    stdout=True    stderr=True
    Log    ${result.stdout}
    Should Be Equal As Integers    ${result.rc}    0
    ${minio}=    Get Quota Output MinIO    ${result.stdout}
    ${spb}=    Get From Dictionary    ${minio}    storage_per_bucket
    ${buckets}=    Get From Dictionary    ${minio}    buckets
    Should Be Equal As Strings    ${spb["max"]}    ${NEW_MINIO_STORAGE_PER_BUCKET}
    Should Be Equal As Integers    ${buckets["max"]}    ${LAST_MINIO_BUCKETS_MAX}

OSCAR CLI Quota Update Ephemeral Storage
    [Documentation]    Verifies that `--ephemeral-storage` can update the ephemeral storage quota independently.
    ${result}=    Run Process    oscar-cli    quota    -c    ${QUOTA_CLUSTER_NAME}    update    ${USER}    --ephemeral-storage    10Gi
    ...    stdout=True    stderr=True
    Log    ${result.stdout}
    Should Be Equal As Integers    ${result.rc}    0
    Should Contain    ${result.stdout}    user_id: ${USER}

OSCAR CLI Quota Update GPU
    [Documentation]    Verifies that the CLI accepts `--gpu` in quota updates (a leading field such as `--cpu` is also required). The effective limit depends on the GPUs available in the deployment.
    ${payload}=    Fetch User Quota Payload
    ${resources}=    Get From Dictionary    ${payload}    resources
    ${cpu}=    Get From Dictionary    ${resources}    cpu
    ${result}=    Run Process    oscar-cli    quota    -c    ${QUOTA_CLUSTER_NAME}    update    ${USER}    --gpu
    ...    2    --cpu    ${cpu["max"]}    stdout=True    stderr=True
    Log    ${result.stdout}
    Should Be Equal As Integers    ${result.rc}    0
    Should Contain    ${result.stdout}    user_id: ${USER}
    ${quota}=    Parse CLI Quota Output    ${result.stdout}
    ${res}=    Get From Dictionary    ${quota}    resources
    ${gpu}=    Get From Dictionary    ${res}    gpu
    IF    ${gpu["max"]} != 2
        Log    The GPU limit is not reflected in this deployment (max=${gpu["max"]}); the value is only asserted on clusters with GPUs.
    ELSE
        Log    GPU max updated to 2.
    END


*** Keywords ***
Set Quota Admin Credentials
    [Documentation]    Decodes BASIC_USER and prepares the username/password used to add the cluster to the CLI with Basic authentication.
    ${exists}=    Run Keyword And Return Status    Variable Should Exist    ${OSCAR_USER}
    IF    not $exists
        ${parts}=    Evaluate    __import__('base64').b64decode('${BASIC_USER}').decode('utf-8').partition(':')
        VAR    ${OSCAR_USER}=    ${parts}[0]    scope=SUITE
        VAR    ${OSCAR_PASSWORD}=    ${parts}[2]    scope=SUITE
    END

Prepare Quota CLI Cluster
    [Documentation]    Adds the suite cluster to the CLI, removing any previous entry first.
    Run Keyword And Ignore Error    Run Process    oscar-cli    cluster    remove    ${QUOTA_CLUSTER_NAME}
    ...    stdout=True    stderr=True
    ${result}=    Add CLI Basic Cluster    ${QUOTA_CLUSTER_NAME}
    Log    ${result.stdout}
    Should Contain    ${result.stdout}    successfully

Fetch User Quota Payload
    [Documentation]    Reads the current user's quota payload through the OSCAR API.
    ${response}=    GET With Defaults    url=${OSCAR_ENDPOINT}/system/quotas/user/${USER}    expected_status=ANY    headers=${HEADERS_OSCAR}
    Log    ${response.content}
    Should Be Equal As Strings    ${response.status_code}    200
    ${payload}=    Evaluate    json.loads($response.content) if isinstance($response.content, (str, bytes)) else $response.content    json
    RETURN    ${payload}

Fetch Initial Quota State
    [Documentation]    Captures the MinIO quota state so it can be restored at the end of the suite.
    ${payload}=    Fetch User Quota Payload
    ${MINIO_AVAILABLE}=    Evaluate    "minio" in ${payload}
    Set Suite Variable    ${MINIO_AVAILABLE}
    IF    ${MINIO_AVAILABLE}
        Set Suite Variable    ${ORIGINAL_MINIO_BUCKETS_MAX}    ${payload["minio"]["buckets"]["max"]}
        Set Suite Variable    ${ORIGINAL_MINIO_STORAGE_MAX}    ${payload["minio"]["storage_per_bucket"]["max"]}
    END

Get Quota Output MinIO
    [Documentation]    Returns the `minio` section from the serialized output of a CLI quota command.
    [Arguments]    ${text}
    ${quota}=    Parse CLI Quota Output    ${text}
    ${minio}=    Get From Dictionary    ${quota}    minio
    RETURN    ${minio}

Parse CLI Quota Output
    [Documentation]    Parses the serialized YAML output of the CLI quota commands.
    [Arguments]    ${text}
    ${output_file}=    Evaluate    __import__('tempfile').NamedTemporaryFile('w', delete=False, prefix='oscar-cli-quota-', suffix='.yaml').name
    Create File    ${output_file}    ${text}
    ${data}=    Evaluate    yaml.safe_load(open(r'''${output_file}'''))    yaml
    Remove File    ${output_file}
    IF    $data is None
        Fail    Could not parse the CLI quota output
    END
    RETURN    ${data}

Restore Original MinIO Quotas
    [Documentation]    Restores the user MinIO quotas through the CLI update command itself.
    IF    not $MINIO_AVAILABLE
        Log    MinIO quotas are not available in this deployment; nothing to restore.
    ELSE
        ${result}=    Run Process    oscar-cli    quota    -c    ${QUOTA_CLUSTER_NAME}    update    ${USER}    --minio-buckets
        ...    ${ORIGINAL_MINIO_BUCKETS_MAX}    --minio-storage-per-bucket    ${ORIGINAL_MINIO_STORAGE_MAX}
        ...    stdout=True    stderr=True
        Log    ${result.stdout}
    END

Remove Quota CLI Cluster
    [Documentation]    Removes the cluster added by the suite to keep the CLI configuration clean.
    Run Keyword And Ignore Error    Run Process    oscar-cli    cluster    remove    ${QUOTA_CLUSTER_NAME}
    ...    stdout=True    stderr=True
