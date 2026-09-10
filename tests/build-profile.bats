#!/usr/bin/env bats

setup() {
  export CLP_TEST_MODE=1
  export CLP_ROOT="${BATS_TEST_TMPDIR}/root"
  export CLP_LOG_FILE="${CLP_ROOT}/manager.log"
  export CLP_STATE_DIR="${CLP_ROOT}/state"
  export CLP_OPT_ALT="${CLP_ROOT}/opt/alt"
  export CLP_CACHE_DIR="${CLP_ROOT}/cache"
  export CLP_SRC_DIR="${CLP_ROOT}/src"
  export CLP_BUILD_DIR="${CLP_ROOT}/build"
  mkdir -p "${CLP_OPT_ALT}/php84/usr/bin" "${CLP_STATE_DIR}"
  cat > "${CLP_OPT_ALT}/php84/usr/bin/php-config" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo 8.4.24 ;;
  --extension-dir) echo /opt/alt/php84/usr/lib64/php/modules ;;
  *) exit 1 ;;
esac
EOF
  cat > "${CLP_OPT_ALT}/php84/usr/bin/php" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"-i"* ]]; then
  printf '%s\n' 'PHP API => 20240924' 'Zend Module Api No => 20240924' \
    'Zend Extension Build => API420240924,NTS' 'Thread Safety => disabled' 'Debug Build => no'
else
  echo 8.4
fi
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' > "${CLP_OPT_ALT}/php84/usr/bin/phpize"
  chmod +x "${CLP_OPT_ALT}/php84/usr/bin/"*
  cat > "${CLP_STATE_DIR}/installs.json" <<'EOF'
{"schema_version":1,"installs":[{
  "php_slot":"php84", "php_version":"8.4.0", "phalcon_version":"5.9.3",
  "phalcon_git_ref":"v5.9.3-nuagerie-zephir130", "module_name":"phalcon593.so",
  "cflags":"-O2", "ini_dependencies":["pdo"]
}]}
EOF
}

@test "profile selection is narrow and custom refs retain their build path" {
  run bash -c 'source lib/common.sh; source lib/build.sh
    [[ "$(clp_build_profile_for_target 5.9.3 php84 v5.9.3)" == "$CLP_P593_PROFILE" ]]
    [[ "$(clp_build_profile_for_target 5.9.3 php84 v5.9.3-nuagerie-zephir130)" == "$CLP_P593_PROFILE" ]]
    [[ -z "$(clp_build_profile_for_target 5.9.3 php83 v5.9.3)" ]]
    [[ -z "$(clp_build_profile_for_target 5.20.3 php85 v5.20.3)" ]]
    [[ -z "$(clp_build_profile_for_target 5.9.3 php84 custom-ref)" ]]'
  [ "$status" -eq 0 ]
}

@test "legacy reinstall uses upstream ref and preserves module without dry-run writes" {
  before="$(sha256sum "${CLP_STATE_DIR}/installs.json")"
  run bin/cl-phalcon --dry-run reinstall --php php84 --module phalcon593 --skip-cagefs --skip-conflicts
  [ "$status" -eq 0 ]
  [[ "$output" == *"prepare source checkout v5.9.3 at"* ]]
  [[ "$output" == *"apply build profile phalcon-5.9.3-php84-zephir1.3.0-v1"* ]]
  [[ "$output" == *"build phalcon593.so for php84"* ]]
  [[ "$output" != *"nuagerie-zephir130"* ]]
  [ "$before" = "$(sha256sum "${CLP_STATE_DIR}/installs.json")" ]
  [ ! -e "${CLP_CACHE_DIR}" ]
  [ ! -e "${CLP_SRC_DIR}" ]
  [ ! -e "${CLP_BUILD_DIR}" ]
}

@test "update of a legacy record retains its reproducible profile" {
  run bin/cl-phalcon --dry-run update --php php84 --skip-cagefs --skip-conflicts
  [ "$status" -eq 0 ]
  [[ "$output" == *"NEEDED"* ]]
  [[ "$output" == *"prepare source checkout v5.9.3 at"* ]]
  [[ "$output" == *"apply build profile phalcon-5.9.3-php84-zephir1.3.0-v1"* ]]
  [[ "$output" == *"build phalcon593.so for php84"* ]]
}

@test "unknown stored profiles fail before preparing a checkout" {
  jq '.installs[0].build_profile="future-profile"' "${CLP_STATE_DIR}/installs.json" > "${CLP_STATE_DIR}/new.json"
  mv "${CLP_STATE_DIR}/new.json" "${CLP_STATE_DIR}/installs.json"
  run bin/cl-phalcon --dry-run reinstall --php php84 --module phalcon593 --skip-cagefs --skip-conflicts
  [ "$status" -ne 0 ]
  [[ "$output" == *"Unsupported or mismatched stored build profile"* ]]
  [[ "$output" != *"prepare source checkout"* ]]
}

@test "legacy ref rejects unsupported slots before fetching sources" {
  run bin/cl-phalcon --dry-run install --php php84,php85 --phalcon 5.9.3 --git-ref v5.9.3-nuagerie-zephir130 --skip-cagefs --skip-conflicts
  [ "$status" -ne 0 ]
  [[ "$output" == *"supported only for php84"* ]]
  [[ "$output" != *"prepare source checkout"* ]]
}

@test "upgrade selects the new target recipe rather than inheriting the old one" {
  run bin/cl-phalcon --dry-run upgrade --php php84 --phalcon 5.20.3 --skip-cagefs --skip-conflicts
  [ "$status" -eq 0 ]
  [[ "$output" == *"build phalcon520.so for php84"* ]]
  [[ "$output" != *"apply build profile"* ]]
}

@test "verified cache is reused and tampered cache is rejected" {
  printf 'fixture' > "${CLP_ROOT}/artifact"
  expected="$(sha256sum "${CLP_ROOT}/artifact" | cut -d ' ' -f 1)"
  run bash -c 'source lib/common.sh; source lib/build.sh
    curl() { exit 99; }
    clp_fetch_verified_artifact https://example.invalid/artifact "$1" "$2"' _ "$expected" "${CLP_ROOT}/artifact"
  [ "$status" -eq 0 ]
  printf 'tampered' > "${CLP_ROOT}/artifact"
  run bash -c 'source lib/common.sh; source lib/build.sh
    clp_fetch_verified_artifact https://example.invalid/artifact "$1" "$2"' _ "$expected" "${CLP_ROOT}/artifact"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Cached artifact SHA256 mismatch"* ]]
}

@test "download with wrong checksum is never promoted into cache" {
  run bash -c 'source lib/common.sh; source lib/build.sh
    curl() { while (($#)); do if [[ "$1" == --output ]]; then printf wrong > "$2"; return; fi; shift; done; }
    clp_fetch_verified_artifact https://example.invalid/artifact wrong-sha "$CLP_CACHE_DIR/artifact"'
  [ "$status" -ne 0 ]
  [[ "$output" == *"Downloaded artifact SHA256 mismatch"* ]]
  [ ! -e "${CLP_CACHE_DIR}/artifact" ]
  [ -z "$(find "${CLP_CACHE_DIR}" -type f -print)" ]
}

@test "profile refuses a source revision different from the pinned input" {
  git init -q "${CLP_ROOT}/source"
  git -C "${CLP_ROOT}/source" -c user.name=Test -c user.email=test@example.invalid -c commit.gpgsign=false commit --allow-empty -qm fixture
  run bash -c 'source lib/common.sh; source lib/build.sh
    clp_prepare_profile_source "$CLP_P593_PROFILE" "$CLP_ROOT/source" "$CLP_OPT_ALT/php84/usr/bin/php"'
  [ "$status" -ne 0 ]
  [[ "$output" == *"Source commit does not match pinned"* ]]
  [ ! -e "${CLP_CACHE_DIR}" ]
}

@test "successful mock install records provenance and reinstalls the same profile" {
  run bash -c 'source lib/common.sh; source lib/metadata.sh; source lib/detect.sh
    source lib/build.sh; source lib/install.sh
    clp_build_phalcon_module() {
      [[ "${8}" == "$CLP_P593_PROFILE" ]]
      CLP_BUILT_MODULE_PATH="$CLP_ROOT/staged.so"
      printf fixture > "$CLP_BUILT_MODULE_PATH"
    }
    clp_prepare_source_checkout() { CLP_SOURCE_CHECKOUT_PATH="$CLP_SRC_DIR/cphalcon-$1"; }
    CLP_YES=1
    clp_cmd_reinstall --php php84 --module phalcon593 --skip-cagefs --skip-conflicts
    jq -e --arg profile "$CLP_P593_PROFILE" --arg commit "$CLP_P593_COMMIT" \
      ".installs[0] | .build_profile == \$profile and .build_provenance.source_commit == \$commit
       and .phalcon_git_ref == \"v5.9.3\" and .module_name == \"phalcon593.so\"
       and .ini_dependencies == [\"pdo\"]" "$CLP_METADATA_FILE"
    clp_cmd_reinstall --php php84 --module phalcon593 --skip-cagefs --skip-conflicts
    grep -qx extension=phalcon593.so "$CLP_OPT_ALT/php84/etc/php.d.all/phalcon593.ini"'
  [ "$status" -eq 0 ]
}

@test "generation failure stops before phpize and module installation" {
  cat > "${CLP_OPT_ALT}/php84/usr/bin/php" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == -n ]]; then echo 8.4; else exit 42; fi
EOF
  run bash -c 'source lib/common.sh; source lib/build.sh; source lib/install.sh; source lib/detect.sh
    git() {
      if [[ "$1" == clone ]]; then mkdir -p "$3";
      elif [[ "$3" == rev-parse ]]; then echo "$CLP_P593_COMMIT"; fi
    }
    clp_fetch_verified_artifact() { :; }
    clp_install_module_file() { touch "$CLP_ROOT/installed"; }
    clp_install_one php84 5.9.3 v5.9.3 phalcon593 0 -O2 pdo unused'
  [ "$status" -ne 0 ]
  [[ "$output" == *"Zephir generation failed"* ]]
  [[ "$output" != *"Compiling Phalcon"* ]]
  [ ! -e "${CLP_ROOT}/installed" ]
}

@test "profile build uses regenerated ext even when stale amalgamation remains" {
  run bash -c 'source lib/common.sh; source lib/build.sh
    git() { [[ "$1" == clone ]]; mkdir -p "$3/build/phalcon"; touch "$3/build/phalcon/config.m4"; }
    clp_prepare_profile_source() {
      mkdir -p "$2/ext"
      touch "$2/ext/config.m4"
      printf "#!/usr/bin/env bash\nexit 0\n" > "$2/ext/configure"
      chmod +x "$2/ext/configure"
    }
    make() { [[ "$PWD" == */src/ext ]]; mkdir -p modules; printf fixture > modules/phalcon.so; }
    clp_build_phalcon_module unused php84 "$CLP_OPT_ALT/php84/usr/bin/phpize" \
      "$CLP_OPT_ALT/php84/usr/bin/php-config" unused phalcon593 -O2 "$CLP_P593_PROFILE" "$CLP_OPT_ALT/php84/usr/bin/php"
    [[ "$(cat "$CLP_BUILT_MODULE_PATH")" == fixture ]]'
  [ "$status" -eq 0 ]
}
