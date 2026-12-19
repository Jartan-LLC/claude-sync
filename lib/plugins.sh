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
    local line id="" scope="" entries=()
    local plugin_id_re='^[[:space:]]*"id":[[:space:]]*"([^"]+)"'
    local plugin_scope_re='^[[:space:]]*"scope":[[:space:]]*"([^"]+)"'
    while IFS= read -r line; do
        if [[ $line =~ $plugin_id_re ]]; then
            if [[ -n $id && -n $scope && $id == *@* && ${id#*@} != builtin ]]; then
                entries+=("$id"$'\t'"$scope")
            fi
            id=${BASH_REMATCH[1]}
            scope=""
        elif [[ $line =~ $plugin_scope_re ]]; then
            scope=${BASH_REMATCH[1]}
        fi
    done
    if [[ -n $id && -n $scope && $id == *@* && ${id#*@} != builtin ]]; then
        entries+=("$id"$'\t'"$scope")
    fi
    ((${#entries[@]} == 0)) || printf '%s\n' "${entries[@]}"
}

# Runs the claude command BIN for the config directory CONFIG_DIR, bounded by timeout when
# BOUNDED is non-empty. The command and its arguments follow.
claude_run() {
    local config_dir=$1 bin=$2 bounded=$3
    shift 3
    if [[ -n $bounded ]]; then
        CLAUDE_CONFIG_DIR=$config_dir timeout -k 10 60 "$bin" "$@" </dev/null
    else
        CLAUDE_CONFIG_DIR=$config_dir "$bin" "$@" </dev/null
    fi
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
        if [[ -n $target ]] && [[ $(docker container inspect --format \
            "{{range .Mounts}}{{if eq .Destination \"$folder_path\"}}{{.Type}}{{end}}{{end}}" \
            "$name" 2>/dev/null) != bind ]]; then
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
    local marketplaces_text marketplace_ids
    marketplaces_text=$(known_marketplace_names "$known")
    marketplace_ids=$(installed_plugin_ids "$installed")
    [[ -n $marketplaces_text || -n $marketplace_ids ]] || return 0

    if ! command -v claude >/dev/null 2>&1; then
        printf 'claude-sync: the claude command is not on PATH, so Claude Code marketplaces and plugins were not reconciled; install Claude Code, or run these where Claude Code uses this folder:\n' >&2
        local marketplace
        while IFS= read -r marketplace; do
            [[ -n $marketplace ]] || continue
            printf '  CLAUDE_CONFIG_DIR=%q claude plugin marketplace update %s\n' "$target" "$marketplace" >&2
        done <<<"$marketplaces_text"
        printf '  then run "CLAUDE_CONFIG_DIR=%q claude plugin update ID --scope SCOPE" for each plugin in %s (see docs/caveats.md, Plugins).\n' \
            "$target" "$installed" >&2
        return 0
    fi

    local bin bounded=""
    bin=$(command -v claude)
    command -v timeout >/dev/null 2>&1 && bounded=1
    local list id scope marketplace entry seen existing failed=0
    local -a markets=() plugins=()
    if ! list=$(claude_run "$target" "$bin" "$bounded" plugins list --json 2>/dev/null); then
        printf 'claude-sync: could not list Claude Code plugins, so marketplaces and plugins were not reconciled; run "CLAUDE_CONFIG_DIR=%q claude plugin marketplace update NAME" and "CLAUDE_CONFIG_DIR=%q claude plugin update ID --scope SCOPE" yourself (see docs/caveats.md, Plugins).\n' \
            "$target" "$target" >&2
        return 0
    fi
    while IFS=$'\t' read -r id scope; do
        [[ -n $id ]] || continue
        marketplace=${id#*@}
        seen=""
        for existing in "${markets[@]}"; do
            [[ $existing != "$marketplace" ]] || seen=1
        done
        [[ -n $seen ]] || markets+=("$marketplace")
        seen=""
        for existing in "${plugins[@]}"; do
            [[ $existing != "$id"$'\t'"$scope" ]] || seen=1
        done
        [[ -n $seen ]] || plugins+=("$id"$'\t'"$scope")
    done < <(plugin_entries <<<"$list")
    ((${#plugins[@]})) || return 0

    for marketplace in "${markets[@]}"; do
        if ! claude_run "$target" "$bin" "$bounded" plugins marketplace update "$marketplace" >/dev/null 2>&1; then
            failed=1
            printf 'claude-sync: could not update Claude Code marketplace %s; run: CLAUDE_CONFIG_DIR=%q claude plugin marketplace update %s\n' \
                "$marketplace" "$target" "$marketplace" >&2
        fi
    done
    for entry in "${plugins[@]}"; do
        IFS=$'\t' read -r id scope <<<"$entry"
        if ! claude_run "$target" "$bin" "$bounded" plugins update "$id" --scope "$scope" >/dev/null 2>&1; then
            failed=1
            printf 'claude-sync: could not update Claude Code plugin %s; run: CLAUDE_CONFIG_DIR=%q claude plugin update %s --scope %s\n' \
                "$id" "$target" "$id" "$scope" >&2
        fi
    done
    if ((failed == 0)); then
        printf 'Reconciled Claude Code marketplaces and plugins.\n'
    fi
    return 0
}
