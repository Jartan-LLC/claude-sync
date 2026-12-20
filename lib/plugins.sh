# shellcheck shell=bash
# Reconciles Claude Code's marketplaces and plugins after a join.

# Prints the marketplace names recorded in a known_marketplaces.json, one per line.
known_marketplace_names() {
    [[ -f $1 ]] || return 0
    sed -n 's/^  "\([^"]*\)": {$/\1/p' "$1"
}

# Prints the installed plugin ids in an installed_plugins.json, one per line.
installed_plugin_ids() {
    [[ -f $1 ]] || return 0
    sed -n 's/^    "\([^"]*@[^"]*\)": \[$/\1/p' "$1"
}

# Prints "ID<TAB>SCOPE" for each non-builtin plugin in the JSON `claude plugins list
# --json` prints on stdin. No jq at runtime: users need it only for tests.
plugin_entries() {
    local line id="" scope="" entry
    local -a entries=()
    local id_field_re='^[[:space:]]*"id":[[:space:]]*"([^"]+)"'
    local scope_field_re='^[[:space:]]*"scope":[[:space:]]*"([^"]+)"'
    while IFS= read -r line; do
        if [[ $line =~ $id_field_re ]]; then
            [[ -z $id || -z $scope ]] || entries+=("$id"$'\t'"$scope")
            id=${BASH_REMATCH[1]}
            scope=""
        elif [[ $line =~ $scope_field_re ]]; then
            scope=${BASH_REMATCH[1]}
        fi
    done
    [[ -z $id || -z $scope ]] || entries+=("$id"$'\t'"$scope")
    ((${#entries[@]})) || return 0
    for entry in "${entries[@]}"; do
        IFS=$'\t' read -r id scope <<<"$entry"
        [[ $id == *@* && ${id#*@} != builtin ]] || continue
        printf '%s\n' "$entry"
    done
}

# Runs the claude BIN for config directory CONFIG_DIR, under timeout when BOUNDED is
# non-empty. The claude arguments follow.
claude_run() {
    local config_dir=$1 bin=$2 bounded=$3
    shift 3
    local -a prefix=()
    [[ -z $bounded ]] || prefix=(timeout -k 10 60)
    CLAUDE_CONFIG_DIR=$config_dir "${prefix[@]}" "$bin" "$@" </dev/null
}

# Prints the commands to run by hand for TARGET. Marketplace names are read from stdin;
# INSTALLED is the installed_plugins.json named in the closing line.
print_manual_commands() {
    local target=$1 installed=$2 marketplace
    while IFS= read -r marketplace; do
        [[ -n $marketplace ]] || continue
        printf '  CLAUDE_CONFIG_DIR=%q claude plugin marketplace update %s\n' "$target" "$marketplace" >&2
    done
    printf '  then run "CLAUDE_CONFIG_DIR=%q claude plugin update ID --scope SCOPE" for each plugin in %s (see docs/caveats.md, Plugins).\n' \
        "$target" "$installed" >&2
}

# Best-effort: after a join, refresh the marketplaces installed plugins come from and the
# plugins themselves, so they load without a cache-miss. Never fails the join. Only a
# directory target can be reconciled: a Docker volume's files are not on this host, and
# recording a temporary path in known_marketplaces.json would corrupt the records.
reconcile_plugins() {
    local target="" kind=path
    if [[ $mode == host ]]; then
        target=$folder_path
    else
        target=$(current_target "$name") || target=""
        if [[ -n $target ]] && docker volume inspect "$target" >/dev/null 2>&1; then
            kind=volume
        fi
    fi
    [[ -n $target ]] || return 0

    if [[ $kind == volume ]]; then
        # shellcheck disable=SC2016 # expanded by sh
        if in_folder '[ -s "$1/plugins/known_marketplaces.json" ] || [ -s "$1/plugins/installed_plugins.json" ]' \
            sh "$folder_path" 2>/dev/null; then
            printf 'claude-sync: this instance syncs Docker volume %s, whose files are not on this host, so Claude Code marketplaces and plugins were not reconciled; run "claude plugin marketplace update NAME" for each marketplace, then "claude plugin update ID --scope SCOPE" for each plugin, in an environment that uses the volume (see docs/caveats.md, Plugins).\n' \
                "$target" >&2
        fi
        return 0
    fi

    local known=$target/plugins/known_marketplaces.json installed=$target/plugins/installed_plugins.json
    local marketplaces_text plugin_ids
    marketplaces_text=$(known_marketplace_names "$known")
    plugin_ids=$(installed_plugin_ids "$installed")
    [[ -n $marketplaces_text || -n $plugin_ids ]] || return 0

    if ! command -v claude >/dev/null 2>&1; then
        printf 'claude-sync: the claude command is not on PATH, so Claude Code marketplaces and plugins were not reconciled; install Claude Code, or run these where Claude Code uses this folder:\n' >&2
        print_manual_commands "$target" "$installed" <<<"$marketplaces_text"
        return 0
    fi

    local bin bounded="" list
    bin=$(command -v claude)
    command -v timeout >/dev/null 2>&1 && bounded=1
    if ! list=$(claude_run "$target" "$bin" "$bounded" plugins list --json 2>/dev/null); then
        printf 'claude-sync: could not list Claude Code plugins, so marketplaces and plugins were not reconciled; run "CLAUDE_CONFIG_DIR=%q claude plugin marketplace update NAME" and "CLAUDE_CONFIG_DIR=%q claude plugin update ID --scope SCOPE" yourself (see docs/caveats.md, Plugins).\n' \
            "$target" "$target" >&2
        return 0
    fi

    local id scope marketplace entry
    # Newline-framed, so each name is matched as a whole line when dropping repeats.
    local marketplaces=$'\n' plugins=$'\n'
    while IFS=$'\t' read -r id scope; do
        [[ -n $id ]] || continue
        marketplace=${id#*@}
        [[ $marketplaces == *$'\n'"$marketplace"$'\n'* ]] || marketplaces+="$marketplace"$'\n'
        entry="$id"$'\t'"$scope"
        [[ $plugins == *$'\n'"$entry"$'\n'* ]] || plugins+="$entry"$'\n'
    done < <(plugin_entries <<<"$list")
    [[ $plugins != $'\n' ]] || return 0

    local failed=0
    while IFS= read -r marketplace; do
        [[ -n $marketplace ]] || continue
        if ! claude_run "$target" "$bin" "$bounded" plugins marketplace update "$marketplace" >/dev/null 2>&1; then
            failed=1
            printf 'claude-sync: could not update Claude Code marketplace %s; run: CLAUDE_CONFIG_DIR=%q claude plugin marketplace update %s\n' \
                "$marketplace" "$target" "$marketplace" >&2
        fi
    done <<<"$marketplaces"
    while IFS=$'\t' read -r id scope; do
        [[ -n $id ]] || continue
        if ! claude_run "$target" "$bin" "$bounded" plugins update "$id" --scope "$scope" >/dev/null 2>&1; then
            failed=1
            printf 'claude-sync: could not update Claude Code plugin %s; run: CLAUDE_CONFIG_DIR=%q claude plugin update %s --scope %s\n' \
                "$id" "$target" "$id" "$scope" >&2
        fi
    done <<<"$plugins"
    if ((failed == 0)); then
        printf 'Reconciled Claude Code marketplaces and plugins.\n'
    fi
    return 0
}
