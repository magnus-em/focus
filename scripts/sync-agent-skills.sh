#!/usr/bin/env bash
# Syncs canonical Focus Coach skills + MCP harness from agent-skills/ into:
#   1. Antigravity global plugin: ~/.gemini/config/plugins/focus-coach/ (default)
#   2. Optional --all flag also mirrors skills into ~/.claude/skills/ and ~/.codex/skills/
#      so Claude Code and Codex run the exact same grills whenever Neon hits quota.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$REPO_DIR/agent-skills"
AGY_PLUGIN="$HOME/.gemini/config/plugins/focus-coach"

sync_agy() {
    mkdir -p "$AGY_PLUGIN/skills" "$AGY_PLUGIN/rules"
    cp "$SRC/plugin.json" "$AGY_PLUGIN/plugin.json"
    cp "$SRC/mcp_config.json" "$AGY_PLUGIN/mcp_config.json"
    cp "$SRC/rules/AGENTS.md" "$AGY_PLUGIN/rules/AGENTS.md"
    for skill in focus-briefing jane-street-quant quant-research-math cs-systems-grill frontier-ml-loop; do
        mkdir -p "$AGY_PLUGIN/skills/$skill"
        cp "$SRC/$skill/SKILL.md" "$AGY_PLUGIN/skills/$skill/SKILL.md"
    done
    echo "Synced Antigravity plugin → $AGY_PLUGIN"
}

sync_other_agents() {
    for target in "$HOME/.claude/skills" "$HOME/.codex/skills"; do
        mkdir -p "$target"
        for skill in focus-briefing jane-street-quant quant-research-math cs-systems-grill frontier-ml-loop; do
            mkdir -p "$target/$skill"
            cp "$SRC/$skill/SKILL.md" "$target/$skill/SKILL.md"
        done
        echo "Mirrored portable skills → $target"
    done
    echo "To wire the same MCP server into Claude Code, run:"
    echo "  claude mcp add focus-harness -- python3 $REPO_DIR/scripts/focus-mcp.py"
}

sync_agy
if [[ "${1:-}" == "--all" ]]; then
    sync_other_agents
fi
