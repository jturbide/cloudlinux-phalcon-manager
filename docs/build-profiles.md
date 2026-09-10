# Reproducible build profiles

PHP 8.4 builds of upstream Phalcon 5.9.3 automatically use
`phalcon-5.9.3-php84-zephir1.3.0-v1`. The older release's generated C needs
regeneration for this PHP/compiler combination. The profile does this in the
isolated build workspace, preserving the upstream source cache.

## Pinned inputs

| Input | Revision / SHA256 |
| --- | --- |
| [Phalcon v5.9.3 source](https://github.com/phalcon/cphalcon/tree/a58902f7e6ffc714fa30b2a50eef1e670e8e9a67) | `a58902f7e6ffc714fa30b2a50eef1e670e8e9a67` |
| [Upstream local-variable collision patch](https://github.com/phalcon/cphalcon/commit/d15da18d8fc1515666be7507e5d0ef3fab3f1451) | `99372ddd8cc54409c13c0e9ad5bc29b5077dd1b6a06ccec3fd3850c8fee3363b` |
| [Zephir 1.3.0 PHAR](https://github.com/zephir-lang/zephir/releases/tag/1.3.0) | `b5f3c288626e73d507fdd185aac37de56d4e7cfcbdef0d851c645c077749b07b` |

The manager verifies the source commit, downloads the patch and PHAR over HTTPS,
checks both SHA256 values, applies the patch, and runs `zephir.phar generate`
with the target slot's PHP 8.4 binary. `ZEPHIR_FORCE_PHP_PARSER=1` selects the
parser bundled in that verified PHAR. It builds `ext/` explicitly; the stale
`build/phalcon/` amalgamation must not take precedence. No blanket compiler
warning suppression is added.

Additional requirements: `curl`, `sha256sum`, and a functioning PHP 8.4 CLI
capable of running the PHAR (including Phar support). Zephir's normal runtime
requirements must be available in that CLI. No native Zephir parser extension
installation is needed. Artifacts are cached under the manager's `cache/`
directory and checked on every use. A checksum, patch, or generation failure
stops before module/INI replacement. Investigate a checksum mismatch; do not
weaken the expected checksum to make a download pass.

## Install and maintenance

```bash
cl-phalcon --dry-run install --php php84 --phalcon 5.9.3 --module phalcon593
cl-phalcon install --php php84 --phalcon 5.9.3 --module phalcon593 --yes
cl-phalcon validate --php php84 --module phalcon593
```

`--module phalcon59` is also valid; the profile never renames a selected module.
Other PHP slots, custom `--git-ref` values, and Phalcon 5.20.3 retain their
existing build path. This profile does not claim PHP 8.5 compatibility for
Phalcon 5.9.3. Prefer official CloudLinux RPMs for PHP 7.2/Phalcon 3.

Install metadata records `build_profile` and `build_provenance`. Reinstall and
update preserve the recipe, module name, flags and INI dependencies. Unknown or
mismatched stored profile identifiers stop the rebuild. Upgrade selects a
recipe for the **new target**, rather than carrying an older version's patch
forward.

Older PHP 8.4/5.9.3 records using `v5.9.3-nuagerie-zephir130` are translated to
the pinned upstream `v5.9.3` recipe on their next requested rebuild, even with
an empty source cache. Successful installation updates their metadata; old
local source checkouts are retained. There is no automatic rebuild just to
rewrite metadata, and installing a newer manager alone changes no PHP module
or account selection. Preview an existing install with:

```bash
cl-phalcon --dry-run reinstall --php php84 --module phalcon593
cl-phalcon rebuild-needed --php php84 --module phalcon593
```

## Validation scope

The recipe has been compiled from an empty source/artifact cache with PHP
8.4.12 and GCC 14.2.0 in an isolated Debian container. Extension loading,
reported Phalcon 5.9.3, FactoryDefault DI and Collection operations passed.
Zephir emits warnings about deprecated strict-type syntax and unavailable
optional class declarations in the old source. The build and runtime smoke
checks complete without suppressing these warnings.

Mock-root tests cover legacy metadata, reinstall/update/upgrade, checksum and
source rejection, generation failure, regenerated-source selection, dry-run
non-mutation and provenance persistence. This is build/runtime evidence, not
application acceptance or a new CloudLinux server deployment. Compiler flags,
PHP patch versions and host libraries can change the resulting binary hash;
the recipe pins source preparation rather than promising identical binaries
across different hosts.
