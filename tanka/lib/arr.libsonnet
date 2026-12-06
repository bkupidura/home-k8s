{
  local v1 = $.k.core.v1,
  local p = v1.persistentVolumeClaim,
  local pv = v1.persistentVolume,
  arr: {
    arr: $.k.core.v1.namespace.new('arr'),
    pv: pv.new('arr-media')
        + pv.spec.withCapacity({ storage: '5000Gi' })
        + pv.spec.withAccessModes(['ReadWriteMany'])
        + pv.spec.withPersistentVolumeReclaimPolicy('Retain')
        + pv.spec.withStorageClassName('')
        + pv.spec.withMountOptions(['nfsvers=4.2', 'noatime', 'hard'])
        + pv.spec.nfs.withServer(std.extVar('secrets').truenas.host)
        + pv.spec.nfs.withPath('/mnt/HDD/k8s/nfs/media')
        + pv.spec.claimRef.withNamespace('arr')
        + pv.spec.claimRef.withName('media'),
    pvc: p.new('media')
         + p.metadata.withNamespace('arr')
         + p.spec.withAccessModes(['ReadWriteMany'])
         + p.spec.withStorageClassName('')
         + p.spec.withVolumeName('arr-media')
         + p.spec.resources.withRequests({ storage: '5000Gi' }),
  },
}
