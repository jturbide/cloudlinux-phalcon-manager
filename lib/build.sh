#!/usr/bin/env bash
set -Eeuo pipefail

# Versioned recipe: changing any input requires a new profile identifier.
CLP_P593_PROFILE="phalcon-5.9.3-php84-zephir1.3.0-v1"
CLP_P593_COMMIT="a58902f7e6ffc714fa30b2a50eef1e670e8e9a67"
CLP_P593_PATCH_COMMIT="d15da18d8fc1515666be7507e5d0ef3fab3f1451"
CLP_P593_PATCH_SHA256="99372ddd8cc54409c13c0e9ad5bc29b5077dd1b6a06ccec3fd3850c8fee3363b"
CLP_P593_ZEPHIR_SHA256="b5f3c288626e73d507fdd185aac37de56d4e7cfcbdef0d851c645c077749b07b"

clp_build_profile_for_target() {
    local version="$1" slot="$2" ref="$3" stored_profile="${4:-}"
    local profile=""
    if [[ "${ref}" == "v5.9.3-nuagerie-zephir130" ]]; then
        [[ "${version}/${slot}" == "5.9.3/php84" ]] || clp_die "The legacy 5.9.3 local ref is supported only for php84."
        ref="v5.9.3"
    fi
    if [[ "${version}/${slot}/${ref}" == "5.9.3/php84/v5.9.3" ]]; then
        profile="${CLP_P593_PROFILE}"
    fi
    if [[ -n "${stored_profile}" && "${stored_profile}" != "${profile}" ]]; then
        clp_die "Unsupported or mismatched stored build profile: ${stored_profile}."
    fi
    printf '%s\n' "${profile}"
}

clp_upstream_source_ref() {
    if [[ "$1" == "v5.9.3-nuagerie-zephir130" ]]; then
        printf 'v5.9.3\n'
    else
        printf '%s\n' "$1"
    fi
}

clp_fetch_verified_artifact() {
    local url="$1" expected_sha="$2" destination="$3"
    if [[ "${CLP_DRY_RUN}" == "1" ]]; then
        printf 'DRY-RUN: fetch and verify SHA256 %s from %s\n' "${expected_sha}" "${url}"
        return 0
    fi
    clp_require_commands curl sha256sum
    if [[ -e "${destination}" ]]; then
        [[ "$(clp_sha256 "${destination}")" == "${expected_sha}" ]] || clp_die "Cached artifact SHA256 mismatch: ${destination}."
        return 0
    fi
    clp_ensure_dir "$(dirname "${destination}")"
    local temporary
    temporary="$(mktemp "${destination}.XXXXXX")"
    if ! curl --fail --location --silent --show-error --proto '=https' --proto-redir '=https' \
        --connect-timeout 30 --max-time 300 --output "${temporary}" "${url}"; then
        rm -f -- "${temporary}"
        clp_die "Could not download build artifact: ${url}."
    fi
    if [[ "$(clp_sha256 "${temporary}")" != "${expected_sha}" ]]; then
        rm -f -- "${temporary}"
        clp_die "Downloaded artifact SHA256 mismatch: ${url}."
    fi
    mv -- "${temporary}" "${destination}"
}

clp_prepare_profile_source() {
    local profile="$1" work_src="$2" php_binary="$3"
    [[ "${profile}" == "${CLP_P593_PROFILE}" ]] || clp_die "Unknown build profile: ${profile}."
    if [[ "${CLP_DRY_RUN}" == "1" ]]; then
        printf 'DRY-RUN: apply build profile %s (pinned source, verified patch, Zephir 1.3.0; build regenerated ext/)\n' "${profile}"
        return 0
    fi
    [[ "$(git -C "${work_src}" rev-parse HEAD)" == "${CLP_P593_COMMIT}" ]] || clp_die "Source commit does not match pinned ${profile} input."
    clp_require_executable "${php_binary}" "PHP 8.4 generator runtime"
    [[ "$("${php_binary}" -n -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')" == "8.4" ]] || clp_die "The ${profile} generator requires PHP 8.4."
    local artifact_dir="${CLP_CACHE_DIR%/}/${profile}"
    local patch_file="${artifact_dir}/collision.patch"
    local generator="${artifact_dir}/zephir-1.3.0.phar"
    clp_fetch_verified_artifact \
        "https://github.com/phalcon/cphalcon/commit/${CLP_P593_PATCH_COMMIT}.patch" \
        "${CLP_P593_PATCH_SHA256}" "${patch_file}"
    clp_fetch_verified_artifact \
        "https://github.com/zephir-lang/zephir/releases/download/1.3.0/zephir.phar" \
        "${CLP_P593_ZEPHIR_SHA256}" "${generator}"
    clp_run git -C "${work_src}" apply --check "${patch_file}" || clp_die "Profile patch does not apply cleanly."
    clp_run git -C "${work_src}" apply "${patch_file}" || clp_die "Profile patch failed."
    (
        cd "${work_src}"
        # Keep parser provenance independent of any locally installed extension.
        export ZEPHIR_FORCE_PHP_PARSER=1
        clp_run "${php_binary}" "${generator}" generate
    ) || clp_die "Zephir generation failed for ${profile}."
    [[ -f "${work_src}/ext/config.m4" ]] || clp_die "Zephir did not produce ext/config.m4."
}

clp_build_profile_provenance() {
    local profile="$1"
    if [[ -z "${profile}" ]]; then
        printf 'null\n'
        return 0
    fi
    [[ "${profile}" == "${CLP_P593_PROFILE}" ]] || clp_die "Unknown build profile: ${profile}."
    jq -n --arg source_commit "${CLP_P593_COMMIT}" \
        --arg patch_commit "${CLP_P593_PATCH_COMMIT}" --arg patch_sha256 "${CLP_P593_PATCH_SHA256}" \
        --arg zephir_sha256 "${CLP_P593_ZEPHIR_SHA256}" \
        '{source_commit: $source_commit, patch_commit: $patch_commit, patch_sha256: $patch_sha256,
          zephir_version: "1.3.0", zephir_sha256: $zephir_sha256, parser: "bundled-php", extension_source: "ext"}'
}

clp_source_ref_for_version() {
    local phalcon_version="$1"
    local explicit_ref="$2"

    if [[ -n "${explicit_ref}" ]]; then
        printf '%s\n' "${explicit_ref}"
    else
        printf 'v%s\n' "${phalcon_version}"
    fi
}

clp_safe_ref_name() {
    local ref="$1"
    printf '%s\n' "${ref}" | sed 's/[^A-Za-z0-9._-]/_/g'
}

clp_prepare_source_checkout() {
    local git_ref="$1"
    local safe_ref
    safe_ref="$(clp_safe_ref_name "${git_ref}")"

    CLP_SOURCE_CHECKOUT_PATH="${CLP_SRC_DIR%/}/cphalcon-${safe_ref}"

    if [[ "${CLP_DRY_RUN}" == "1" ]]; then
        printf 'DRY-RUN: prepare source checkout %q at %q\n' "${git_ref}" "${CLP_SOURCE_CHECKOUT_PATH}"
        return 0
    fi

    clp_ensure_dir "${CLP_SRC_DIR}"

    if [[ ! -d "${CLP_SOURCE_CHECKOUT_PATH}/.git" ]]; then
        clp_info "Cloning cphalcon ${git_ref} into ${CLP_SOURCE_CHECKOUT_PATH}"
        clp_run git clone --depth 1 --branch "${git_ref}" "${CLP_GITHUB_REPO}" "${CLP_SOURCE_CHECKOUT_PATH}"
        return 0
    fi

    clp_info "Refreshing cphalcon checkout ${git_ref} in ${CLP_SOURCE_CHECKOUT_PATH}"
    clp_run git -C "${CLP_SOURCE_CHECKOUT_PATH}" fetch --tags origin
    clp_run git -C "${CLP_SOURCE_CHECKOUT_PATH}" checkout --force "${git_ref}"
}

clp_build_jobs() {
    local jobs="1"

    if command -v getconf >/dev/null 2>&1; then
        jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1')"
    fi

    if [[ ! "${jobs}" =~ ^[0-9]+$ || "${jobs}" -lt 1 ]]; then
        jobs="1"
    fi

    printf '%s\n' "${jobs}"
}

clp_find_cphalcon_extension_source() {
    local work_src="$1"
    local candidate

    for candidate in \
        "${work_src}/build/phalcon" \
        "${work_src}/ext"; do
        if [[ -f "${candidate}/config.m4" ]]; then
            printf '%s\n' "${candidate}"
            return 0
        fi
    done

    while IFS= read -r candidate; do
        dirname "${candidate}"
        return 0
    done < <(find "${work_src}" -path '*/.git' -prune -o -type f -name config.m4 -print | sort)

    clp_die "Could not find cphalcon generated extension source with config.m4 under ${work_src}."
}

clp_build_phalcon_module() {
    local source_checkout="$1"
    local php_slot="$2"
    local phpize="$3"
    local php_config="$4"
    local _extension_dir="$5"
    local module_base="$6"
    local cflags="$7"
    local build_profile="${8:-}"
    local php_binary="${9:-}"

    CLP_BUILT_MODULE_PATH=""

    if [[ "${CLP_DRY_RUN}" == "1" ]]; then
        if [[ -n "${build_profile}" ]]; then
            clp_prepare_profile_source "${build_profile}" "${source_checkout}" "${php_binary}"
        fi
        CLP_BUILT_MODULE_PATH="${CLP_BUILD_DIR%/}/dry-run-${php_slot}-${module_base}.so"
        printf 'DRY-RUN: build %s for %s using %s and %s\n' "${module_base}.so" "${php_slot}" "${phpize}" "${php_config}"
        return 0
    fi

    clp_require_commands git gcc make
    clp_require_executable "${phpize}" "phpize for ${php_slot}"
    clp_require_executable "${php_config}" "php-config for ${php_slot}"

    clp_ensure_dir "${CLP_BUILD_DIR}"

    local stage_dir
    stage_dir="$(mktemp -d "${CLP_BUILD_DIR%/}/build-${php_slot}-${module_base}.XXXXXX")"
    clp_path_is_under "${stage_dir}" "${CLP_BUILD_DIR}" || clp_die "Unsafe build staging directory: ${stage_dir}"

    local work_src="${stage_dir}/src"

    clp_info "Creating isolated build workspace: ${stage_dir}"
    clp_run git clone "${source_checkout}" "${work_src}"

    local extension_source_dir
    if [[ -n "${build_profile}" ]]; then
        clp_prepare_profile_source "${build_profile}" "${work_src}" "${php_binary}"
        # The shipped amalgamation is stale; only the regenerated tree is valid.
        extension_source_dir="${work_src}/ext"
    else
        extension_source_dir="$(clp_find_cphalcon_extension_source "${work_src}")"
    fi

    (
        cd "${extension_source_dir}"
        export CC="gcc"
        export CFLAGS="${cflags}"
        export CPPFLAGS="${CPPFLAGS:+${CPPFLAGS} }-DPHALCON_RELEASE"
        export echo=echo

        clp_info "Compiling Phalcon in ${PWD} for ${php_slot}"

        if [[ -f Makefile ]]; then
            clp_run make clean
            clp_run "${phpize}" --clean || true
        fi

        clp_run "${phpize}"
        clp_run ./configure --silent "--with-php-config=${php_config}" --enable-phalcon
        clp_run make -s "-j$(clp_build_jobs)"
    )

    local found_module=""
    if [[ -f "${extension_source_dir}/modules/phalcon.so" ]]; then
        found_module="${extension_source_dir}/modules/phalcon.so"
    else
        found_module="$(find "${extension_source_dir}" -type f -name phalcon.so -print -quit)"
    fi

    [[ -n "${found_module}" && -f "${found_module}" ]] || clp_die "Build completed but no phalcon.so was found under ${extension_source_dir}."

    CLP_BUILT_MODULE_PATH="${stage_dir}/${module_base}.so"
    clp_run cp -p "${found_module}" "${CLP_BUILT_MODULE_PATH}"
    clp_info "Built staged module: ${CLP_BUILT_MODULE_PATH}"
}
