#!/usr/bin/env bash
# Tests update-pkgs.sh with stubbed nix, git and python3: no network, no builds.
# Run from the dev shell: nix develop -c bash tests/update-pkgs-test.sh
# The stubs are written with literal $ signs on purpose.
# The test functions are called by name, which shellcheck does not see.
# shellcheck disable=SC2016,SC2329

set -uo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/update-pkgs.sh"

AUTO=ttf-ms-win11-auto
FOD=ttf-ms-win11-fod-auto
ALL=ttf-ms-win11-auto-all
FONTS=("$AUTO" "$AUTO-korean" "$FOD-hans" "$FOD-hant")
SOURCES=("$AUTO-source" "$FOD-source")

fake_hash() {
    printf 'sha256-%s=' "$(printf '%s' "$1" | sha256sum | cut -c1-43)"
}

# Prints the stored output hash of a package, or nothing.
hash_of() {
    case "$1" in
    *-source) jq -r --arg name "$1" '.[$name] // ""' sources.json 2>/dev/null ;;
    ttf-ms-win11-auto-all) jq -r '.outputHash // ""' all.json 2>/dev/null ;;
    *) jq -r '.outputHash // ""' "pkgs/$1.json" 2>/dev/null ;;
    esac
}
export -f fake_hash hash_of

write_stubs() {
    mkdir bin
    cat >bin/git <<'EOF'
#!/usr/bin/env bash
# git clone URL DIR
mkdir -p "$3" && cp "fixtures/$(basename "$2" .git)" "$3/PKGBUILD"
EOF
    cat >bin/python3 <<'EOF'
#!/usr/bin/env bash
echo "Stub Font"
EOF
    cat >bin/nix <<'EOF'
#!/usr/bin/env bash
mismatch() {
    echo "error: hash mismatch in fixed-output derivation '/nix/store/stub-$1.drv':
         specified: sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
            got:    $(fake_hash "$1")" >&2
    exit 1
}
for arg; do [[ $arg == path:.#* ]] && name="${arg#path:.#}"; done
if [[ $1 == eval ]]; then
    printf '/nix/store/stub-%s.drv' "${name%.drvPath}"
    exit
fi
echo "$name" >>"$BUILD_LOG"
if [[ $name == "${FAIL_BUILD:-}" ]]; then
    echo "error: stub failure" >&2
    exit 1
fi
[[ $name == "${NESTED_MISMATCH:-}" ]] && mismatch ttf-ms-win11-auto-source
[[ -z $(hash_of "$name") ]] && mismatch "$name"
mkdir -p "out/$name" && touch "out/$name/font.ttf"
echo "$PWD/out/$name"
EOF
    chmod +x bin/*
}

write_fixtures() {
    mkdir fixtures
    cat >"fixtures/$AUTO" <<'EOF'
pkgbase=ttf-ms-win11-auto
pkgname=($pkgbase{,-korean})
pkgver=10.0
pkgrel=1
_iso="https://example.invalid/auto.iso"
_latin=(arial.ttf calibri.ttf)
_korean=(malgun.ttf)
prepare() {
      7z e -aoa "${_mountpoint}/sources/install.wim" \
        Windows/{Fonts/"*".{ttf,ttc},System32/Licenses/neutral/"*"/"*"/license.rtf}
}
package_ttf-ms-win11-auto() {
    _package ${_latin[@]}
}
package_ttf-ms-win11-auto-korean() {
    _package ${_korean[@]}
}
EOF
    cat >"fixtures/$FOD" <<'EOF'
pkgbase=ttf-ms-win11-fod-auto
pkgname=($pkgbase{-hans,-hant})
pkgver=26100.1
pkgrel=1
_iso="https://example.invalid/fod.iso"
hans=(simhei.ttf)
hant=(kaiu.ttf mingliu.ttc)
prepare() {
      7z e -aoa "${_mountpoint}/LanguagesAndOptionalFeatures/*Fonts*.cab" \
        "*/*".{ttf,ttc}
}
package_ttf-ms-win11-fod-auto-hans() {
    _package ${hans[@]}
}
package_ttf-ms-win11-fod-auto-hant() {
    _package ${hant[@]}
}
EOF
}

run() {
    PATH="$PWD/bin:$PATH" bash "$SCRIPT" "$@" >>run.log 2>&1
}

built() {
    grep -cxF -- "$1" "$BUILD_LOG"
}

snapshot() {
    cat pkgs/*.json sources.json all.json README.md | sha256sum
    ls pkgs
}

bump_auto() {
    sed -i 's/^pkgrel=1$/pkgrel=2/' "fixtures/$AUTO"
}

drop_korean_hash() {
    jq 'del(.outputHash)' "pkgs/$AUTO-korean.json" >tmp.json && mv tmp.json "pkgs/$AUTO-korean.json"
}

fail() {
    echo "  $*"
    exit 1
}

eq() {
    [[ $2 == "$3" ]] || fail "$1: expected '$3', got '$2'"
}

# Leaves a finished update behind, with an empty build log.
finished() {
    run update || fail "initial update failed"
    : >"$BUILD_LOG"
}

all_hashes_right() {
    local name
    for name in "${FONTS[@]}" "${SOURCES[@]}" "$ALL"; do
        eq "hash of $name" "$(hash_of "$name")" "$(fake_hash "$name")"
    done
}

test_fresh() {
    run update || fail "update failed"
    all_hashes_right
    local name
    for name in "${SOURCES[@]}"; do
        eq "builds of $name" "$(built "$name")" 1
    done
    for name in "${FONTS[@]}"; do
        eq "names of $name" "$(jq -c .fontNames "pkgs/$name.json")" '["Stub Font"]'
        grep -qF -- "- \`$name\`:" README.md || fail "$name is not in the README"
    done
    ! grep -q -- '-source' README.md || fail "the README lists a source"
    eq archive "$(jq -r .archive "pkgs/$FOD-hans.json")" 'LanguagesAndOptionalFeatures/*Fonts*.cab'
    eq parentDir "$(jq -r .parentDir "pkgs/$FOD-hans.json")" '*/'
    eq parentDir "$(jq -r .parentDir "pkgs/$AUTO.json")" 'Windows/Fonts/'
}

test_unchanged() {
    finished
    local before
    before="$(snapshot)"
    run update || fail "update failed"
    eq builds "$(cat "$BUILD_LOG")" ""
    eq files "$(snapshot)" "$before"
}

test_package_hash_missing() {
    finished
    drop_korean_hash
    run update || fail "update failed"
    all_hashes_right
    eq "builds of $AUTO-source" "$(built "$AUTO-source")" 0
    eq "builds of $FOD-source" "$(built "$FOD-source")" 0
    eq "builds of $FOD-hans" "$(built "$FOD-hans")" 0
    [[ $(built "$AUTO-korean") -ge 1 ]] || fail "$AUTO-korean was not built"
    [[ $(built "$ALL") -ge 1 ]] || fail "$ALL was not built"
}

test_new_version() {
    finished
    bump_auto
    run update || fail "update failed"
    all_hashes_right
    eq version "$(jq -r .version "pkgs/$AUTO-korean.json")" 10.0-2
    eq "builds of $AUTO-source" "$(built "$AUTO-source")" 1
    eq "builds of $FOD-source" "$(built "$FOD-source")" 0
    eq "builds of $FOD-hans" "$(built "$FOD-hans")" 0
    [[ $(built "$ALL") -ge 1 ]] || fail "$ALL was not built"
}

# The source is rebuilt when upstream changes what it extracts, even if the
# version stays the same.
test_metadata_changed() {
    finished
    sed -i 's/^_korean=.*/_korean=(malgunbd.ttf malgun.ttf)/' "fixtures/$AUTO"
    run update || fail "update failed"
    all_hashes_right
    eq files "$(jq -c '.files | sort' "pkgs/$AUTO-korean.json")" '["malgun.ttf","malgunbd.ttf"]'
    eq "builds of $AUTO-source" "$(built "$AUTO-source")" 1
    eq "builds of $AUTO" "$(built "$AUTO")" 0
    eq "builds of $FOD-source" "$(built "$FOD-source")" 0
    [[ $(built "$ALL") -ge 1 ]] || fail "$ALL was not built"
}

test_package_gone() {
    finished
    sed -i -e 's/{-hans,-hant}/-hans/' -e "/^package_$FOD-hant/,/^}/d" "fixtures/$FOD"
    run update || fail "update failed"
    [[ ! -e pkgs/$FOD-hant.json ]] || fail "the JSON file is still there"
    eq "builds of $FOD-source" "$(built "$FOD-source")" 1
    ! grep -qF -- "$FOD-hant" README.md || fail "the README still lists the package"
}

# Packages come from pkgname, so the layout of their functions does not matter.
test_reformatted_function() {
    finished
    local before
    before="$(snapshot)"
    sed -i "s/^package_$AUTO-korean() {$/& # Korean/" "fixtures/$AUTO"
    grep -q '# Korean' "fixtures/$AUTO" || fail "the fixture did not change"
    run update || fail "update failed"
    eq files "$(snapshot)" "$before"
}

# A package that is listed but has no function is an error, not a removal.
test_function_missing() {
    finished
    local before
    before="$(snapshot)"
    sed -i "/^package_$AUTO-korean/,/^}/d" "fixtures/$AUTO"
    ! run update || fail "update succeeded"
    eq files "$(snapshot)" "$before"
}

test_resume() {
    finished
    local name rel=1
    for name in "$AUTO-source" "$AUTO-korean" "$ALL"; do
        sed -i "s/^pkgrel=$rel$/pkgrel=$((rel + 1))/" "fixtures/$AUTO"
        rel=$((rel + 1))
        ! FAIL_BUILD="$name" run update || fail "update succeeded although $name failed"
        eq "hash of $name after the failure" "$(hash_of "$name")" ""
        run update || fail "second update failed after $name"
        all_hashes_right
    done
}

test_nested_mismatch() {
    finished
    drop_korean_hash
    ! NESTED_MISMATCH="$AUTO-korean" run update || fail "update succeeded"
    eq "hash of $AUTO-korean" "$(hash_of "$AUTO-korean")" ""
}

test_unparsable() {
    finished
    local before
    before="$(snapshot)"
    bump_auto
    sed -i -e 's/7z e -aoa/7zz x/' "fixtures/$AUTO"
    ! run update || fail "update succeeded"
    eq files "$(snapshot)" "$before"
    eq builds "$(cat "$BUILD_LOG")" ""
}

test_force() {
    finished
    local before name
    before="$(snapshot)"
    run force-update || fail "update failed"
    eq files "$(snapshot)" "$before"
    for name in "${SOURCES[@]}"; do
        eq "builds of $name" "$(built "$name")" 1
    done
}

run_test() {
    local dir="$TMP/$1"
    mkdir "$dir" && cd "$dir" || exit 1
    mkdir pkgs
    printf '%s\n' '<!-- begin generated by extract-names -->' '<!-- end generated by extract-names -->' >README.md
    export BUILD_LOG="$dir/build.log"
    : >"$BUILD_LOG"
    write_stubs
    write_fixtures
    if ("test_$1") >"$dir/failure"; then
        echo "ok $1"
    else
        echo "FAIL $1"
        cat "$dir/failure"
        tail -n 5 run.log | sed 's/^/  | /'
        return 1
    fi
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pids=()
for test in fresh unchanged package_hash_missing new_version metadata_changed package_gone \
    reformatted_function function_missing resume nested_mismatch unparsable force; do
    (run_test "$test") >"$TMP/$test.result" 2>&1 &
    pids+=($!)
done
status=0
for pid in "${pids[@]}"; do
    wait "$pid" || status=1
done
cat "$TMP"/*.result
exit "$status"
