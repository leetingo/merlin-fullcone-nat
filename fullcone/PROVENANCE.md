# Third-party binaries

The repository does not hold these files. Put them at these paths before a
build. `build-release.sh` checks each against `manifest.tsv`.

| Path | SHA-256 |
| --- | --- |
| `payload/bcmhnd-4.19.294-aarch64/xt_FULLCONENAT.ko` | `ebcd9aefa624ce6d5d97808eccfa02b38498cce17e679ce8956952919a1351b1` |
| `payload/bcmhnd-4.19.294-aarch64/libipt_FULLCONENAT.so` | `57f5a1c2fc8db34713966143186d99e2f7851524b9c20748e3a9e694cd197790` |
| `payload/bcmhnd-4.19.294-aarch64/libip6t_FULLCONENAT.so` | `540b63d074a42ebbc93b29e74ed16e2ce63768d8584511bdc770871bc6f7d96a` |
| `tools/gostun` | `5f7212c6b9965f38606cd3a1844ee1f27e3eed56c3bb43852a072f1d9075d767` |

The module and the xtables libraries come from the KoolCenter FullCone 1.1.2
package. The module's metadata names the author of
<https://github.com/Chion82/netfilter-full-cone-nat> (GPL-2.0). `gostun` points
to <https://github.com/oneclickvirt/gostun> (Apache-2.0). Its license text is
in `LICENSES/`.

To use other builds, build them from those sources for your router, then
update the hashes in `manifest.tsv`.
