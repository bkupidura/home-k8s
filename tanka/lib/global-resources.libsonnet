{
  local v1 = $.k.core.v1,
  local c = v1.container,
  falco+: {
    exception+:: {
      restic: {
        // restic SFTP/SSH reads /root/.ssh
        'incubating-restic-ssh-info-exception.yaml': std.manifestYamlDoc([
          {
            macro: 'user_known_read_ssh_information_activities',
            condition: 'or (container.image.repository=docker.io/restic/restic) or (container.id!=host and not container.image.repository exists and proc.name="runc:[1:CHILD]" and proc.cmdline="runc:[1:CHILD] init" and fd.name=/root/.ssh)',
            override: {
              condition: 'append',
            },
          },
        ]),
        // restic-canary reads random files from real backups; files can have setgid/setuid
        'incubating-restic-canary-restore-chmod-exception.yaml': std.manifestYamlDoc([
          {
            macro: 'user_known_set_setuid_or_setgid_bit_conditions',
            condition: 'or (container.image.repository=docker.io/restic/restic and container.name=canary and proc.name=restic)',
            override: {
              condition: 'append',
            },
          },
        ]),
      },
    },
  },
  restic_check: {
    [std.format('restic_check_%s', repo_name)]: $._custom.cronjob.new(std.format('restic-check-%s', repo_name), 'home-infra', '15 17 * * *', [
                                                  c.new('check', $._version.restic.image)
                                                  + c.withEnvFrom(v1.envFromSource.secretRef.withName(std.format('restic-secrets-%s', repo_name)))
                                                  + c.withEnvMap({
                                                    RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                                  })
                                                  + c.securityContext.withReadOnlyRootFilesystem(true)
                                                  + c.withVolumeMounts([
                                                    v1.volumeMount.new('tmp', '/tmp', false),
                                                  ])
                                                  + c.withCommand([
                                                    '/bin/sh',
                                                    '-ec',
                                                    std.join('\n', [
                                                      'restic forget --keep-within 7d --keep-daily 30 --keep-weekly 12 --keep-monthly 6 --prune',
                                                      'restic check --read-data-subset 10%',
                                                    ]),
                                                  ])
                                                  + if std.get(std.extVar('secrets').restic.repo[repo_name], 'ssh_key', false) != false then c.withVolumeMountsMixin([
                                                    v1.volumeMount.new('ssh', '/root/.ssh', false),
                                                  ]) else {},
                                                ])
                                                + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                                                  { name: 'tmp', emptyDir: {} },
                                                ])
                                                + if std.get(std.extVar('secrets').restic.repo[repo_name], 'ssh_key', false) != false then $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumesMixin([
                                                  v1.volume.fromSecret('ssh', std.format('restic-ssh-%s', repo_name)) + v1.volume.secret.withDefaultMode(256),
                                                ]) else {}
    for repo_name in std.objectFields(std.extVar('secrets').restic.repo)
  },
  restic_check_full: {
    [std.format('restic_check_full_%s', repo_name)]: $._custom.cronjob.new(std.format('restic-check-full-%s', repo_name), 'home-infra', '30 06 * * 6', [
                                                       c.new('check', $._version.restic.image)
                                                       + c.withEnvFrom(v1.envFromSource.secretRef.withName(std.format('restic-secrets-%s', repo_name)))
                                                       + c.withEnvMap({
                                                         RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                                       })
                                                       + c.securityContext.withReadOnlyRootFilesystem(true)
                                                       + c.withVolumeMounts([
                                                         v1.volumeMount.new('tmp', '/tmp', false),
                                                       ])
                                                       + c.withCommand([
                                                         '/bin/sh',
                                                         '-ec',
                                                         std.join('\n', [
                                                           'restic check --read-data || { rc=$?; restic unlock || true; exit $rc; }',
                                                         ]),
                                                       ])
                                                       + if std.get(std.extVar('secrets').restic.repo[repo_name], 'ssh_key', false) != false then c.withVolumeMountsMixin([
                                                         v1.volumeMount.new('ssh', '/root/.ssh', false),
                                                       ]) else {},
                                                     ])
                                                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                                                       { name: 'tmp', emptyDir: {} },
                                                     ])
                                                     + if std.get(std.extVar('secrets').restic.repo[repo_name], 'ssh_key', false) != false then $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumesMixin([
                                                       v1.volume.fromSecret('ssh', std.format('restic-ssh-%s', repo_name)) + v1.volume.secret.withDefaultMode(256),
                                                     ]) else {}
    for repo_name in std.objectFields(std.extVar('secrets').restic.repo)
  },
  restic_unlock: {
    [std.format('restic_unlock_%s', repo_name)]: $._custom.cronjob.new(std.format('restic-unlock-%s', repo_name), 'home-infra', '10 */2 * * *', [
                                                   c.new('unlock', $._version.restic.image)
                                                   + c.withEnvFrom(v1.envFromSource.secretRef.withName(std.format('restic-secrets-%s', repo_name)))
                                                   + c.withEnvMap({
                                                     RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                                   })
                                                   + c.securityContext.withReadOnlyRootFilesystem(true)
                                                   + c.withVolumeMounts([
                                                     v1.volumeMount.new('tmp', '/tmp', false),
                                                   ])
                                                   + c.withCommand([
                                                     '/bin/sh',
                                                     '-ec',
                                                     std.join('\n', [
                                                       'restic unlock',
                                                     ]),
                                                   ])
                                                   + if std.get(std.extVar('secrets').restic.repo[repo_name], 'ssh_key', false) != false then c.withVolumeMountsMixin([
                                                     v1.volumeMount.new('ssh', '/root/.ssh', false),
                                                   ]) else {},
                                                 ])
                                                 + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                                                   { name: 'tmp', emptyDir: {} },
                                                 ])
                                                 + if std.get(std.extVar('secrets').restic.repo[repo_name], 'ssh_key', false) != false then $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumesMixin([
                                                   v1.volume.fromSecret('ssh', std.format('restic-ssh-%s', repo_name)) + v1.volume.secret.withDefaultMode(256),
                                                 ]) else {}
    for repo_name in std.objectFields(std.extVar('secrets').restic.repo)
  },
  restic_canary: {
    config: v1.configMap.new('restic-canary', {
              'canary.conf': std.join('\n', std.flatMap(
                function(host) std.map(
                  function(f) if std.get(f, 'hash', '') != '' then std.format('%s %s %s', [host, f.filename, f.hash]) else std.format('%s %s', [host, f.filename]),
                  std.extVar('secrets').restic.canary[host],
                ),
                std.objectFields(std.extVar('secrets').restic.canary),
              )),
            })
            + v1.configMap.metadata.withNamespace('home-infra'),
    canary: $._custom.cronjob.new('restic-canary', 'home-infra', '0 10 * * *', [
              c.new('canary', $._version.restic.image)
              + c.withEnvFrom(v1.envFromSource.secretRef.withName('restic-secrets-default'))
              + c.withEnvMap({
                RESTIC_CACHE_DIR: '/tmp/restic-cache',
              })
              + c.securityContext.withReadOnlyRootFilesystem(true)
              + c.withCommand(['/bin/sh', '-ec', |||
                CONFIG=/canary/canary.conf
                RESTORE_BASE=/tmp/r
                MAX_AGE=$((3 * 86400))
                MAX_REWRITE_PCT=70
                MIN_REWRITE_BYTES=$((50 * 1024 * 1024))
                FAILED=0
                for HOST in $(awk '{print $1}' "${CONFIG}" | sort -u); do
                  echo "Checking: ${HOST}"
                  SNAPSHOT=$(restic snapshots --no-lock --latest 1 -H "${HOST}" --json)
                  LATEST=$(echo "${SNAPSHOT}" | sed -n 's/.*"time":"\([0-9T:-]\{19\}\)[^"]*".*/\1/p')
                  ADDED=$(echo "${SNAPSHOT}" | sed -n 's/.*"data_added":\([0-9]*\).*/\1/p')
                  TOTAL=$(echo "${SNAPSHOT}" | sed -n 's/.*"total_bytes_processed":\([0-9]*\).*/\1/p')
                  if [ -z "${LATEST}" ]; then
                    echo "NO SNAPSHOT: ${HOST}"
                    FAILED=1
                  elif [ $(($(date -u +%s) - $(date -u -D '%Y-%m-%dT%H:%M:%S' -d "${LATEST}" +%s))) -gt ${MAX_AGE} ]; then
                    echo "SNAPSHOT TOO OLD: ${HOST} ${LATEST}Z"
                    FAILED=1
                  fi
                  if [ "${ADDED:-0}" -gt ${MIN_REWRITE_BYTES} ] && [ $((ADDED * 100)) -gt $((TOTAL * MAX_REWRITE_PCT)) ]; then
                    echo "SUSPICIOUS CHANGE: ${HOST} ${ADDED} of ${TOTAL} bytes are new"
                    FAILED=1
                  fi
                  TARGET="${RESTORE_BASE}/${HOST}"
                  INCLUDES=$(awk -v h="${HOST}" '$1==h {printf "--include %s ", $2}' "${CONFIG}")
                  mkdir -p "${TARGET}"
                  if restic restore --no-lock latest -H "${HOST}" ${INCLUDES} --target "${TARGET}" 2>&1; then
                    while IFS= read -r LINE; do
                      set -- ${LINE}
                      FILE=$2; HASH=$3
                      if [ -n "${HASH}" ]; then
                        if ! echo "${HASH}  ${TARGET}${FILE}" | sha256sum -c - 2>&1; then
                          echo "HASH MISMATCH: ${HOST} ${FILE}"
                          FAILED=1
                        fi
                      else
                        if [ ! -f "${TARGET}${FILE}" ]; then
                          echo "FILE MISSING: ${HOST} ${FILE}"
                          FAILED=1
                        fi
                      fi
                    done < <(awk -v h="${HOST}" '$1==h' "${CONFIG}")
                  else
                    echo "RESTORE FAILED: ${HOST}"
                    FAILED=1
                  fi
                  rm -rf "${TARGET}"
                done
                exit ${FAILED}
              |||])
              + c.withVolumeMounts(
                [v1.volumeMount.new('restic-canary', '/canary', false), v1.volumeMount.new('tmp', '/tmp', false)]
                + if std.get(std.extVar('secrets').restic.repo.default, 'ssh_key', false) != false then [v1.volumeMount.new('ssh', '/root/.ssh', false)] else []
              ),
            ])
            + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes(
              [v1.volume.fromConfigMap('restic-canary', 'restic-canary'), { name: 'tmp', emptyDir: {} }]
              + if std.get(std.extVar('secrets').restic.repo.default, 'ssh_key', false) != false then [v1.volume.fromSecret('ssh', 'restic-ssh-default') + v1.volume.secret.withDefaultMode(256)] else []
            ),
  },
  multus_dhcp_lan: {
    apiVersion: 'k8s.cni.cncf.io/v1',
    kind: 'NetworkAttachmentDefinition',
    metadata: {
      name: 'multus-dhcp-lan',
      namespace: 'kube-system',
    },
    spec: {
      config: '{\n            "name": "multus-dhcp-lan",\n            "plugins": [\n                {\n                    "type": "macvlan",\n                    "master": "vlan100",\n                    "ipam": {\n                        "type": "dhcp"\n                    }\n                }\n            ]\n        }',
    },
  },
  multus_dhcp_iot: {
    apiVersion: 'k8s.cni.cncf.io/v1',
    kind: 'NetworkAttachmentDefinition',
    metadata: {
      name: 'multus-dhcp-iot',
      namespace: 'kube-system',
    },
    spec: {
      config: '{\n            "name": "multus-dhcp-iot",\n            "plugins": [\n                {\n                    "type": "macvlan",\n                    "master": "vlan200",\n                    "ipam": {\n                        "type": "dhcp"\n                    }\n                }\n            ]\n        }',
    },
  },
}
