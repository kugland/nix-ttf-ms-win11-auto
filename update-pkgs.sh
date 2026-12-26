#!/usr/bin/env bash

# jq programs are full of literal $ signs.
# shellcheck disable=SC2016
set -euo pipefail
IFS=$'\n\t'

REPOS=(
    "ttf-ms-win11-auto"
    "ttf-ms-win11-fod-auto"
)

# An empty or missing hash means "needs recalculating". Hashes are cleared
# before anything is built, so the next run finishes an interrupted one.

clean() {
    rm -f pkgs/*.{json,json.tmp} sources.json
    rm -rf upstream
}

clone_repo() {
    rm -rf "upstream/$1"
    mkdir -p "upstream/$1"
    git clone "https://aur.archlinux.org/$1.git" "upstream/$1"
}

# update_json FILE JQ_ARGS...: rewrites FILE with jq; a missing file is {}.
update_json() {
    local file="$1"
    shift
    mkdir -p "$(dirname "$file")"
    [[ -f $file ]] || echo '{}' >"$file"
    jq "$@" <"$file" >"$file.tmp"
    mv "$file.tmp" "$file"
}

# get_json FILE KEY: prints a value, or nothing if the file or key is missing.
get_json() {
    [[ -f $1 ]] || return 0
    jq -r --arg key "$2" '.[$key] // "" | if . == [] then "" else . end' <"$1"
}

# list_repo_packages REPO: prints the package names, one per line. Runs in a
# subshell, with default shell options, because it sources the PKGBUILD.
list_repo_packages() (
    set +eu
    IFS=$' \t\n'
    pkgname=()
    # shellcheck disable=SC1090
    source "upstream/$1/PKGBUILD" >/dev/null
    if [[ -z ${pkgname[0]} ]]; then
        echo "❌ $1: No packages found in the PKGBUILD." >&2
        exit 1
    fi
    printf '%s\n' "${pkgname[@]}"
)

# read_pkg_metadata REPO PKG: prints the package's metadata as JSON. Runs in a
# subshell, with default shell options, because it sources the PKGBUILD.
read_pkg_metadata() (
    set +eu
    IFS=$' \t\n'
    # shellcheck disable=SC1090
    source "upstream/$1/PKGBUILD" >/dev/null

    archive="$(sed -Ene '/7z e -aoa/{s|^.*\$\{_mountpoint\}/||; s/".*//;p}' "upstream/$1/PKGBUILD")"
    parent_dir="$(sed -Ene '/^\s*7z e -aoa/{n;s|^\s*||;s|\*".\{.*||;s|[{}"]||g;p}' "upstream/$1/PKGBUILD")"
    files=()
    # shellcheck disable=SC2329
    _package() { files=("$@"); }
    "package_$2" >/dev/null

    for field in pkgver pkgrel _iso archive parent_dir files; do
        if [[ -z ${!field} ]]; then
            echo "❌ $2: Could not read '$field' from the PKGBUILD." >&2
            exit 1
        fi
    done

    # shellcheck disable=SC2154
    jq -n '{$version, $repo, $iso, $archive, $parentDir, $files}' \
        --arg version "$pkgver-$pkgrel" \
        --arg repo "$1" \
        --arg iso "$_iso" \
        --arg archive "$archive" \
        --arg parentDir "$parent_dir" \
        --argjson files "$(printf '%s\n' "${files[@]}" | sort | jq -R . | jq -s .)"
)

# same_metadata PKG METADATA: whether pkgs/PKG.json already has this metadata.
# The order of the files does not matter; it depends on the locale.
same_metadata() {
    [[ -f pkgs/$1.json ]] || return 1
    jq -e --argjson new "$2" '
        def normalize: del(.outputHash, .fontNames) | .files |= sort;
        normalize == ($new | normalize)' <"pkgs/$1.json" >/dev/null
}

# get_output_hash PKG: builds a package whose hash is empty and prints the hash
# Nix reports. A mismatch in one of its dependencies is a failure.
get_output_hash() {
    local pkg="$1" drv build_output hash
    echo "⌛ $pkg: Calculating output hash, please wait..." >&2
    drv="$(nix eval --no-eval-cache --raw "path:.#$pkg.drvPath")" || return 1
    build_output="$(nix build "path:.#$pkg" --no-eval-cache --no-link 2>&1)" || true
    hash="$(awk -v drv="'$drv'" '
        /hash mismatch in fixed-output derivation/ { ours = index($0, drv) }
        ours && $1 == "got:" && $2 ~ /^sha256-/ { print $2; exit }
    ' <<<"$build_output")"
    if [[ -z $hash ]]; then
        echo "❌ $pkg: Build failed without reporting an output hash:" >&2
        tail -n 20 <<<"$build_output" >&2
        return 1
    fi
    printf '%s\n' "$hash"
}
export -f get_output_hash

# The jobs below run in parallel, and each of them evaluates the whole repo. So
# they only print "PKG<TAB>RESULT", and the caller writes the files afterwards.

hash_job() {
    local hash
    hash="$(get_output_hash "$1")" || return 1
    printf '%s\t%s\n' "$1" "$hash"
}
export -f hash_job

names_job() {
    local pkg="$1" out_path font_file font_name
    local font_names=()
    echo "🟢 $pkg: Extracting font names..." >&2
    out_path="$(nix build "path:.#$pkg" --no-eval-cache --no-link --print-out-paths)" || return 1
    while IFS= read -r font_file; do
        font_name="$(python3 -c "from sys import argv; import fontforge; font = fontforge.open(argv[1]); print(font.familyname)" "$font_file" 2>/dev/null)"
        if [[ -z $font_name ]]; then
            echo "❌ $pkg: Could not read the font name of $font_file." >&2
            return 1
        fi
        font_names+=("$font_name")
    done < <(find "$out_path" -type f \( -name "*.ttf" -o -name "*.otf" -o -name "*.ttc" \) | sort)
    printf '%s\t%s\n' "$pkg" "$(printf '%s\n' "${font_names[@]}" | sort | uniq | jq -R . | jq -sc .)"
}
export -f names_job

update_repo() {
    local repo="$1"
    local source_pkg="$repo-source"
    local package_list pkg file hash names results
    local source_stale=""
    local stale=() gone=()
    local -A metadata=()

    clone_repo "$repo"

    # Read everything before changing anything.
    package_list="$(list_repo_packages "$repo")"
    for pkg in $package_list; do
        metadata[$pkg]="$(read_pkg_metadata "$repo" "$pkg")"
        if ! same_metadata "$pkg" "${metadata[$pkg]}"; then
            stale+=("$pkg")
            source_stale=1
        elif [[ -z $(get_json "pkgs/$pkg.json" outputHash) || -z $(get_json "pkgs/$pkg.json" fontNames) ]]; then
            stale+=("$pkg")
        fi
    done
    for file in pkgs/*.json; do
        pkg="$(basename "$file" .json)"
        if [[ $(get_json "$file" repo) == "$repo" && ! -v metadata[$pkg] ]]; then
            gone+=("$file")
            source_stale=1
        fi
    done
    [[ -n $(get_json sources.json "$source_pkg") ]] || source_stale=1

    if [[ -z $source_stale && ${#stale[@]} -eq 0 ]]; then
        echo "✅ $repo: Up to date. Skipping."
        return
    fi

    # The order matters: see the comment at the top.
    update_json all.json '.outputHash = ""'
    if [[ -n $source_stale ]]; then
        update_json sources.json '.[$name] = ""' --arg name "$source_pkg"
    fi
    for pkg in "${stale[@]}"; do
        echo "🟢 $pkg: Updating package metadata..."
        update_json "pkgs/$pkg.json" '$metadata + {outputHash: ""}' --argjson metadata "${metadata[$pkg]}"
    done
    for file in "${gone[@]}"; do
        echo "🗑️ $(basename "$file" .json): No longer in the PKGBUILD. Removing."
        rm "$file"
    done

    if [[ -n $source_stale ]]; then
        hash="$(get_output_hash "$source_pkg")"
        update_json sources.json '.[$name] = $hash' --arg name "$source_pkg" --arg hash "$hash"
        echo "✅ $source_pkg: Updated output hash."
    fi

    if [[ ${#stale[@]} -gt 0 ]]; then
        results="$(parallel --halt now,fail=1 --line-buffer hash_job {} ::: "${stale[@]}")"
        while IFS=$'\t' read -r pkg hash; do
            update_json "pkgs/$pkg.json" '.outputHash = $hash' --arg hash "$hash"
            echo "✅ $pkg: Updated output hash."
        done <<<"$results"

        results="$(parallel --halt now,fail=1 --line-buffer names_job {} ::: "${stale[@]}")"
        while IFS=$'\t' read -r pkg names; do
            update_json "pkgs/$pkg.json" '.fontNames = $names' --argjson names "$names"
        done <<<"$results"
    fi
}

update_all_package() {
    local hash
    if [[ -n $(get_json all.json outputHash) ]]; then
        return
    fi
    hash="$(get_output_hash ttf-ms-win11-auto-all)"
    update_json all.json '.outputHash = $hash' --arg hash "$hash"
    echo "✅ ttf-ms-win11-auto-all: Updated output hash."
}

# Lists the font packages in README.md. The sources are not in pkgs/, so they
# are left out.
update_readme() {
    local pkg
    for pkg in $(basename -s .json pkgs/*.json | sort); do
        echo "- \`$pkg\`:"
        jq -r '.fontNames[] | "  - *\(.)*"' <"pkgs/$pkg.json"
    done >extracted-names.md.tmp

    awk '
        /<!-- begin generated by extract-names -->/ {
            print;
            while ((getline line <"extracted-names.md.tmp") > 0) {
                print line;
            }
            skip = 1;
            next;
        }
        /<!-- end generated by extract-names -->/ {
            skip = 0;
            print;
            next;
        }
        !skip' README.md >README.md.tmp
    mv README.md.tmp README.md
    rm -f extracted-names.md.tmp
}

update_all() {
    local repo
    for repo in "${REPOS[@]}"; do
        update_repo "$repo"
    done
    update_all_package
    update_readme
    echo "✅ Done."
}

case "${1:-}" in
update)
    update_all
    ;;
force-update)
    clean
    update_all
    ;;
*)
    echo "Usage: $0 {update|force-update}"
    exit 1
    ;;
esac
