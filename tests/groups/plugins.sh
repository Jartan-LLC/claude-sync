# shellcheck shell=bash
# group_plugins: after a join, claude-sync reconciles the joining device's Claude Code
# marketplaces and plugins.

readonly pa=${prefix}pa pb=${prefix}pb
own_instances "$pa" "$pb"

# Whether `claude plugins list --json` output has the fixture plugin enabled without errors.
plugin_loaded_json() {
    jq -e 'any(.[]; .id == "demo@grimoire" and .enabled == true and ((.errors // []) | length == 0))' \
        <<<"$1"
}

# Whether `claude plugins list` text has the fixture plugin and no cache-miss.
plugin_loaded_text() {
    grep -qF "demo@grimoire" <<<"$1" && ! grep -Eq 'failed to load|cache-miss' <<<"$1"
}

group_plugins() {
    if ! command -v claude >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
        echo "# plugin reconciliation skipped: claude and git are needed"
        return
    fi
    echo "# plugin reconciliation after a join"
    local base a_dir b_dir a_hidden home_a home_b fixture bare id_a id_b owner out list
    local git_env
    base=$(mktemp -d -p "$TMPDIR" plug.XXXXXX)
    a_dir=$base/a b_dir=$base/b a_hidden=$base/a-hidden
    home_a=$base/home-a home_b=$base/home-b
    fixture=$base/fixture bare=$base/grimoire.git
    mkdir -p "$a_dir" "$b_dir" "$home_a" "$home_b" \
        "$fixture/.claude-plugin" "$fixture/plugins/demo/.claude-plugin"
    cat >"$fixture/.claude-plugin/marketplace.json" <<'EOF'
{"name":"grimoire","owner":{"name":"Fixture"},"plugins":[{"name":"demo","source":"./plugins/demo","description":"Demo plugin"}]}
EOF
    cat >"$fixture/plugins/demo/.claude-plugin/plugin.json" <<'EOF'
{"name":"demo","version":"1.0.0","description":"Demo plugin"}
EOF
    (cd "$fixture" && git init -q && git add -A &&
        git -c user.email=test@example.com -c user.name=Test commit -qm init)
    git clone -q --bare "$fixture" "$bare"
    git_env=(
        GIT_CONFIG_COUNT=2
        "GIT_CONFIG_KEY_0=url.file://$bare.insteadOf"
        GIT_CONFIG_VALUE_0="git@github.com:Jartan-LLC/grimoire.git"
        "GIT_CONFIG_KEY_1=url.file://$bare.insteadOf"
        GIT_CONFIG_VALUE_1="https://github.com/Jartan-LLC/grimoire.git"
    )
    # A locally served fixture marketplace, so the test does not use the network.
    env "${git_env[@]}" HOME="$home_a" CLAUDE_CONFIG_DIR="$a_dir" timeout 60 \
        claude plugin marketplace add Jartan-LLC/grimoire >/dev/null
    env "${git_env[@]}" HOME="$home_a" CLAUDE_CONFIG_DIR="$a_dir" timeout 60 \
        claude plugin install demo@grimoire --scope user >/dev/null
    check "A has the plugin cache that syncs" test -d "$a_dir/plugins/cache/grimoire/demo/1.0.0"
    check "A has its own marketplace clone" test -d "$a_dir/plugins/marketplaces/grimoire"

    claude_sync "$pa" setup --path "$a_dir" --private >/dev/null
    claude_sync "$pb" setup --path "$b_dir" --private >/dev/null
    owner=$(id -u):$(id -g)
    id_a=$(docker exec -u "$owner" "$pa" syncthing device-id)
    id_b=$(docker exec -u "$owner" "$pb" syncthing device-id)
    # A's absolute installLocation must not exist on B, as on another device. Rename A's
    # directory after setup: its running Syncthing's bind mount stays on the files.
    mv "$a_dir" "$a_hidden"

    out=$(env "${git_env[@]}" HOME="$home_a" CLAUDE_SYNC_NAME="$pa" timeout 300 "$bin" \
        pair "$id_b" --address "tcp://$pb:22000" --keep 2>&1)
    check "A keeps its files" grep -qF "Paired with $id_b" <<<"$out"
    out=$(env "${git_env[@]}" HOME="$home_b" CLAUDE_SYNC_NAME="$pb" timeout 300 "$bin" \
        pair "$id_a" --address "tcp://$pa:22000" 2>&1)
    check "B joins through A" grep -qF "Joined through $id_a" <<<"$out"

    check "B has the marketplace clone under its synced folder" \
        test -f "$b_dir/plugins/marketplaces/grimoire/.claude-plugin/marketplace.json"
    check "B's record points at B's own clone" \
        grep -qF "$b_dir/plugins/marketplaces/grimoire" "$b_dir/plugins/known_marketplaces.json"
    list=$(env HOME="$home_b" CLAUDE_CONFIG_DIR="$b_dir" timeout 60 \
        claude plugins list --json 2>/dev/null)
    check "B lists the plugin loaded with no errors" plugin_loaded_json "$list"
    out=$(env HOME="$home_b" CLAUDE_CONFIG_DIR="$b_dir" timeout 60 \
        claude plugins list 2>&1)
    check "B's plugin list has no cache-miss" plugin_loaded_text "$out"
}
