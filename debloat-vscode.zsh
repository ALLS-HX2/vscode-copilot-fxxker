#!/usr/bin/env zsh
#
# debloat-vscode.zsh - remove Copilot / Agent / AI payloads from a packaged
# VS Code (Insiders) macOS app bundle.
#
# The script is conservative by default: it only removes files that are
# dedicated to Copilot / Agent / AI features.  It never rewrites
# node_modules.asar because ElectronAsarIntegrity in Info.plist covers that
# file; the large Copilot SDK payload is stored unpacked next to it.
#
# Default is a dry run.  Pass --apply to modify files.  Use --backup DIR to
# keep a restore copy outside the app bundle.
#
# Tested with zsh 5.9 and python3 3.13 on a VS Code Insiders 1.150 package.
#
emulate -L zsh
setopt pipefail
set -u

typeset -g SCRIPT_NAME="${0:t}"
typeset -g APPLY=0
typeset -g AGGRESSIVE=0
typeset -g PRUNE_CSS=0
typeset -g PATCH_PRODUCT=1
typeset -g RESIGN=0
typeset -g ASSUME_YES=0
typeset -g VERBOSE=0
typeset -g APP_ARG=""
typeset -g BACKUP_DIR=""
typeset -g BACKUP_ROOT=""
typeset -g TOTAL_KB=0
typeset -ga REMOVED_LINES=()

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [options]

Remove Copilot / Agent / AI payloads from a packaged VS Code app.

Options:
  --app PATH          Path to Code.app, its Contents directory, or app dir.
                      Default: auto-detect ./Contents, ./Resources/app, etc.
  --apply             Actually modify files. Default: dry run.
  --dry-run           Print actions only (default).
  --aggressive        Also remove optional AI-adjacent assets (Mermaid
                      extension, AI welcome art) and prune AI CSS.
  --prune-css         Prune AI-only rules from workbench.desktop.main.css.
  --no-product-patch  Do not edit product.json.
  --backup DIR        Move removed files and copy modified metadata to DIR.
                      DIR must be outside the app bundle.
  --resign            Ad-hoc codesign the .app after changes (macOS only).
  --yes               Do not ask for confirmation.
  --verbose           Print extra information.
  -h, --help          Show this help.

Examples:
  $SCRIPT_NAME                       # dry run on ./Contents
  $SCRIPT_NAME --app /Applications/Code.app
  $SCRIPT_NAME --app /Applications/Code.app --apply --backup ~/vscode-backup
  $SCRIPT_NAME --app /Applications/Code.app --apply --aggressive --resign
EOF
}

die()  { print -u2 -- "error: $*"; exit 1; }
warn() { print -u2 -- "warning: $*"; }
info() { print -- "$*"; }

human_kb() {
  local k=${1:-0}
  if (( k >= 1048576 )); then
    printf '%.1f GiB' $(( k / 1048576.0 ))
  elif (( k >= 1024 )); then
    printf '%.1f MiB' $(( k / 1024.0 ))
  else
    printf '%d KiB' "$k"
  fi
}

size_kb() {
  local out
  out=$(du -sk "$1" 2>/dev/null) || return 0
  print -r -- "${out%%[[:space:]]*}"
}

hash_file() {
  python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1" 2>/dev/null
}

backup_file() {
  local item="$1"
  [[ -n "$BACKUP_ROOT" ]] || return 0
  local rel="${item#$CONTENTS/}"
  local dest="$BACKUP_ROOT/$rel"
  mkdir -p "${dest:h}" || die "cannot create backup directory ${dest:h}"
  cp -p "$item" "$dest" || die "cannot back up $rel"
  info "backup  $rel"
}

remove_item() {
  local item="$1"
  local label="$2"
  if [[ ! -e "$item" ]]; then
    (( VERBOSE )) && info "skip (missing): ${item#$CONTENTS/}"
    return 0
  fi

  local kb
  kb=$(size_kb "$item")
  kb=${kb:-0}
  TOTAL_KB=$(( TOTAL_KB + kb ))
  local rel="${item#$CONTENTS/}"

  if (( APPLY )); then
    if [[ -n "$BACKUP_ROOT" ]]; then
      local dest="$BACKUP_ROOT/$rel"
      mkdir -p "${dest:h}" || die "cannot create backup directory ${dest:h}"
      mv "$item" "$dest" || die "cannot move $rel"
      info "moved   $(human_kb "$kb")  $rel"
    else
      rm -rf "$item" || die "cannot remove $rel"
      info "removed $(human_kb "$kb")  $rel"
    fi
  else
    info "would remove $(human_kb "$kb")  $rel  ($label)"
  fi

  REMOVED_LINES+=("$(human_kb "$kb")|$label|$rel")
}

report_asar() {
  local asar="$APP/node_modules.asar"
  [[ -f "$asar" ]] || return 0
  command -v python3 >/dev/null 2>&1 || return 0

  local after
  after=$(hash_file "$asar")
  if [[ -n "$ASAR_HASH_BEFORE" && "$ASAR_HASH_BEFORE" == "$after" ]]; then
    info "asar: unchanged (node_modules.asar was not rewritten)"
  elif [[ -n "$ASAR_HASH_BEFORE" ]]; then
    warn "asar: hash changed unexpectedly"
  fi

  local plist="$CONTENTS/Info.plist"
  [[ -f "$plist" ]] || return 0
  python3 - "$plist" "$asar" <<'PY' || true
import hashlib
import plistlib
import sys

with open(sys.argv[1], 'rb') as f:
    plist = plistlib.load(f)
entry = plist.get('ElectronAsarIntegrity', {}).get(
    'Contents/Resources/app/node_modules.asar')
if not entry:
    raise SystemExit(0)
with open(sys.argv[2], 'rb') as f:
    actual = hashlib.sha256(f.read()).hexdigest()
status = 'match' if actual == entry.get('hash') else 'mismatch (script did not modify asar)'
print(f'asar vs Info.plist: {status}')
PY
}

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------
while (( $# )); do
  case "$1" in
    --app)
      [[ $# -ge 2 ]] || die "--app requires a path"
      APP_ARG="$2"
      shift 2
      ;;
    --apply)          APPLY=1; shift ;;
    --dry-run)        APPLY=0; shift ;;
    --aggressive)     AGGRESSIVE=1; PRUNE_CSS=1; shift ;;
    --prune-css)      PRUNE_CSS=1; shift ;;
    --no-product-patch) PATCH_PRODUCT=0; shift ;;
    --backup)
      [[ $# -ge 2 ]] || die "--backup requires a directory"
      BACKUP_DIR="$2"
      shift 2
      ;;
    --resign)         RESIGN=1; shift ;;
    --yes)            ASSUME_YES=1; shift ;;
    --verbose)        VERBOSE=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    --)               shift; break ;;
    *)                die "unknown option: $1 (try --help)" ;;
  esac
done

# ---------------------------------------------------------------------------
# Locate the app
# ---------------------------------------------------------------------------
if [[ -n "$APP_ARG" ]]; then
  TARGET="${APP_ARG:A}"
else
  if [[ -d "$PWD/Contents/Resources/app" ]]; then
    TARGET="$PWD/Contents"
  elif [[ -d "$PWD/Resources/app" ]]; then
    TARGET="$PWD"
  elif [[ -d "$PWD/Contents" ]]; then
    TARGET="$PWD/Contents"
  else
    die "cannot find a VS Code app; pass --app /path/to/Code.app"
  fi
fi

[[ -n "$TARGET" && "$TARGET" != "/" ]] || die "refusing to operate on /"

if [[ -d "$TARGET/Contents/Resources/app" ]]; then
  CONTENTS="$TARGET/Contents"
  APP="$CONTENTS/Resources/app"
elif [[ -d "$TARGET/Resources/app" ]]; then
  CONTENTS="$TARGET"
  APP="$CONTENTS/Resources/app"
elif [[ -f "$TARGET/product.json" && -d "$TARGET/out" ]]; then
  APP="$TARGET"
  CONTENTS="${TARGET:h:h}"
else
  die "not a VS Code app bundle: $TARGET"
fi

[[ -f "$APP/product.json" ]] || die "missing $APP/product.json"
[[ -f "$APP/out/vs/workbench/workbench.desktop.main.js" ]] \
  || die "missing workbench bundle under $APP/out"
[[ -d "$APP/extensions" ]] || die "missing $APP/extensions"

APP_BUNDLE="${CONTENTS:h}"
MODE="--dry-run"
(( APPLY )) && MODE="--apply"

if [[ -n "$BACKUP_DIR" ]]; then
  BACKUP_DIR="${BACKUP_DIR:A}"
  if [[ "$BACKUP_DIR" == "$CONTENTS" || "$BACKUP_DIR" == "$CONTENTS"/* ]]; then
    die "--backup must be outside the app bundle"
  fi
  BACKUP_ROOT="$BACKUP_DIR/$(date +%Y%m%d-%H%M%S)-$$"
  mkdir -p "$BACKUP_ROOT" || die "cannot create backup root $BACKUP_ROOT"
fi

# ---------------------------------------------------------------------------
# Header / confirmation
# ---------------------------------------------------------------------------
info "== vscode-debloat =="
info "app:  $APP"
info "mode: $([[ $APPLY -eq 1 ]] && print apply || print 'dry run')"
if (( AGGRESSIVE )); then
  info "opts: aggressive (optional assets + CSS pruning)"
elif (( PRUNE_CSS )); then
  info "opts: CSS pruning"
fi
[[ -n "$BACKUP_ROOT" ]] && info "backup: $BACKUP_ROOT"

if (( APPLY && ! ASSUME_YES )); then
  if [[ -t 0 ]]; then
    print -n "This will delete or move files. Continue? [y/N] "
    read -r reply
    [[ "$reply" == [yY] || "$reply" == yes ]] || { info "aborted"; exit 0; }
  else
    die "--apply without --yes needs an interactive terminal"
  fi
fi

if (( APPLY && -z "$BACKUP_ROOT" )); then
  warn "no --backup given; deletions are permanent (keep the original archive)"
fi

APP_KB_BEFORE=$(size_kb "$APP")
APP_KB_BEFORE=${APP_KB_BEFORE:-0}
ASAR_HASH_BEFORE=""
if [[ -f "$APP/node_modules.asar" ]] && command -v python3 >/dev/null 2>&1; then
  ASAR_HASH_BEFORE=$(hash_file "$APP/node_modules.asar")
fi

# ---------------------------------------------------------------------------
# 1. Dedicated Copilot / Agent / AI extensions
# ---------------------------------------------------------------------------
info ""
info "-- extensions --"
remove_item "$APP/extensions/copilot" \
  "GitHub Copilot Chat (built-in Copilot agent)"
remove_item "$APP/extensions/TypeScriptTeam.jsts-chat-features" \
  "JS/TS chat features (Copilot language-model tools)"
remove_item "$APP/extensions/prompt-basics" \
  "prompt/instructions file language support"

# ---------------------------------------------------------------------------
# 2. Agents window and its runtime
# ---------------------------------------------------------------------------
info ""
info "-- agent runtime --"
remove_item "$APP/out/vs/sessions" \
  "Agents window (separate sessions renderer, chat backgrounds, skills)"
remove_item "$APP/out/vs/platform/agentHost" \
  "Agent Host utility process (Copilot SDK bridge)"
remove_item "$APP/out/vs/platform/localTranscription" \
  "on-device dictation / speech-to-text runtime"

# ---------------------------------------------------------------------------
# 3. Chat / voice assets used by the workbench bundle
# ---------------------------------------------------------------------------
info ""
info "-- chat and voice assets --"
remove_item "$APP/out/vs/workbench/contrib/chat" \
  "chat UI assets (chat pet sprites/hats)"
remove_item "$APP/out/vs/workbench/contrib/agentsVoice" \
  "voice-agent sample audio"

# ---------------------------------------------------------------------------
# 4. Copilot SDK native payload (largest single win)
# ---------------------------------------------------------------------------
info ""
info "-- Copilot SDK payload --"
for p in "$APP"/node_modules.asar.unpacked/@microsoft/copilot-sdk-*(N); do
  remove_item "$p" "Copilot SDK native runtime ($(basename "$p"))"
done
# Clean up the now-empty vendor directory, if possible.
if [[ -d "$APP/node_modules.asar.unpacked/@microsoft" ]] \
  && [[ -z "$(ls -A "$APP/node_modules.asar.unpacked/@microsoft" 2>/dev/null)" ]]; then
  rmdir "$APP/node_modules.asar.unpacked/@microsoft" 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# 5. Optional AI-adjacent assets
# ---------------------------------------------------------------------------
if (( AGGRESSIVE )); then
  info ""
  info "-- aggressive: optional AI-adjacent assets --"
  remove_item "$APP/extensions/mermaid-markdown-features" \
    "Mermaid extension (contains a chat output renderer; removing loses Mermaid preview)"
  remove_item "$APP/out/vs/workbench/contrib/welcomeGettingStarted/common/media/customize-ai.svg" \
    "AI welcome artwork"
  remove_item "$APP/out/vs/workbench/contrib/welcomeGettingStarted/common/media/ai-powered-suggestions.svg" \
    "AI suggestions welcome artwork"
  remove_item "$APP/out/vs/workbench/contrib/welcomeGettingStarted/common/media/multi-file-edits.svg" \
    "AI multi-file edits welcome artwork"
fi

# ---------------------------------------------------------------------------
# 6. Prune AI-only CSS (optional)
# ---------------------------------------------------------------------------
if (( PRUNE_CSS )); then
  CSS="$APP/out/vs/workbench/workbench.desktop.main.css"
  if [[ -f "$CSS" ]]; then
    info ""
    info "-- CSS --"
    if ! command -v python3 >/dev/null 2>&1; then
      warn "python3 not found; skipping CSS pruning"
    else
      (( APPLY )) && backup_file "$CSS"
      python3 - "$CSS" "$MODE" <<'PY' || warn "CSS pruning failed"
import re
import sys

AI_RE = re.compile(
    r'(chat|copilot|agent-sessions|agents-voice|agents-window|agent-window|'
    r'voice-glow|dictation|language-model|interactive-session|ai-customization|'
    r'chat-pet|agent-host|sessions-chat|new-chat)', re.I)
GROUP_AT = {'@media', '@supports', '@layer', '@container', '@scope',
            '@document', '@starting-style'}


def skip_string(s, i):
    q = s[i]
    i += 1
    while i < len(s):
        if s[i] == '\\':
            i += 2
            continue
        if s[i] == q:
            return i + 1
        i += 1
    return i


def skip_comment(s, i):
    j = s.find('*/', i + 2)
    return len(s) if j < 0 else j + 2


def read_block(s, i):
    # s[i] == '{'; return body and index just after the matching '}'
    depth = 1
    j = i + 1
    while j < len(s):
        c = s[j]
        if c == '/' and s.startswith('/*', j):
            j = skip_comment(s, j)
            continue
        if c in '"\'':
            j = skip_string(s, j)
            continue
        if c == '\\':
            j += 2
            continue
        if c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                return s[i + 1:j], j + 1
        j += 1
    return s[i + 1:], len(s)


def parse(s):
    nodes = []
    i = 0
    start = 0
    while i < len(s):
        c = s[i]
        if c == '/' and s.startswith('/*', i):
            i = skip_comment(s, i)
            continue
        if c in '"\'':
            i = skip_string(s, i)
            continue
        if c == '(':
            depth = 1
            i += 1
            while i < len(s) and depth:
                if s[i] in '"\'':
                    i = skip_string(s, i)
                    continue
                if s[i] == '(':
                    depth += 1
                elif s[i] == ')':
                    depth -= 1
                i += 1
            continue
        if c == '{':
            prelude = s[start:i]
            body, j = read_block(s, i)
            node = make_block(prelude, body)
            if node is not None:
                nodes.append(node)
            i = j
            start = i
            continue
        if c == ';':
            nodes.append(s[start:i + 1])
            i += 1
            start = i
            continue
        i += 1
    if start < len(s):
        nodes.append(s[start:])
    return nodes


def make_block(prelude, body):
    stripped = prelude.strip()
    low = stripped.lower()
    name = low.split(None, 1)[0] if low.startswith('@') else ''

    if name in GROUP_AT:
        new_body = ''.join(parse(body))
        if not new_body.strip():
            return None
        return prelude + '{' + new_body + '}'

    if name:
        # Keep @font-face, @keyframes, @page, etc. unless the name itself
        # identifies an AI feature.
        if AI_RE.search(stripped):
            return None
        return prelude + '{' + body + '}'

    if AI_RE.search(stripped):
        return None
    return prelude + '{' + body + '}'


def prune(s):
    return ''.join(parse(s))


path = sys.argv[1]
apply = '--apply' in sys.argv
with open(path, encoding='utf-8') as f:
    before = f.read()
after = prune(before)
removed = len(before) - len(after)
blocks = before.count('{') - after.count('{')
print(f'CSS: removed {blocks} AI-related block(s), '
      f'{removed} bytes ({len(before)} -> {len(after)})')
if apply and removed:
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(after)
PY
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 7. product.json: remove AI recommendations / agent config
# ---------------------------------------------------------------------------
if (( PRUNE_CSS && ! PATCH_PRODUCT )); then
  warn "CSS was pruned but --no-product-patch was given; product.json checksum may be stale"
fi

if (( PATCH_PRODUCT )); then
  PRODUCT="$APP/product.json"
  if [[ -f "$PRODUCT" ]]; then
    info ""
    info "-- product.json --"
    if ! command -v python3 >/dev/null 2>&1; then
      warn "python3 not found; skipping product.json patch"
    else
      (( APPLY )) && backup_file "$PRODUCT"
      python3 - "$PRODUCT" "$APP" "$MODE" "$AGGRESSIVE" <<'PY' || warn "product.json patch failed"
import base64
import hashlib
import json
import os
import sys

path = sys.argv[1]
app_dir = sys.argv[2]
mode = sys.argv[3]
aggressive = len(sys.argv) > 4 and sys.argv[4] == '1'
dry = mode == '--dry-run'

with open(path, encoding='utf-8') as f:
    p = json.load(f)

changes = []


def set_key(d, key, value, label=None):
    if not isinstance(d, dict):
        return
    if d.get(key) != value:
        d[key] = value
        changes.append('set ' + (label or key))


def drop_key(d, key, label=None):
    if isinstance(d, dict) and key in d:
        del d[key]
        changes.append('drop ' + (label or key))


def filter_list(d, key, pred, label=None):
    if isinstance(d, dict) and isinstance(d.get(key), list):
        before = d[key]
        after = [x for x in before if not pred(x)]
        if len(after) != len(before):
            d[key] = after
            changes.append(f'filter {label or key} (-{len(before) - len(after)})')


def lower_set(seq):
    return {x.lower() for x in seq}


AI_IDS = lower_set([
    'GitHub.copilot',
    'GitHub.copilot-nightly',
    'GitHub.copilot-chat',
    'openai.chatgpt',
    'Microsoft.foundry-local-chat',
    'FoundryLocal.foundry-local-chat',
    'ms-vscode.vscode-copilot-vision',
    'ms-vscode.vscode-chat-customizations-evaluations',
    'vscode-airlock.airlock',
])
AGGRESSIVE_AI_IDS = lower_set([
    'ms-toolsai.vscode-ai',
    'ms-toolsai.vscode-ai-remote',
    'ms-windows-ai-studio.vscode-foundry-training',
    'ms-vscode.vscode-eng-codereview',
    'ms-autodev.vscode-autodev',
])
TARGET_IDS = AI_IDS | (AGGRESSIVE_AI_IDS if aggressive else set())

# Keep the shape of defaultChatAgent: core code has a few unguarded property
# reads.  Removing the extension itself is enough to disable the agent; the
# values below only remove optional AI surfaces and remote agent endpoints.
set_key(p, 'chatParticipantRegistry', '', 'chatParticipantRegistry (empty)')
set_key(p, 'chatSessionRecommendations', [], 'chatSessionRecommendations (empty)')
set_key(p, 'chatPlanAwarenessTerminalAgents', [], 'chatPlanAwarenessTerminalAgents (empty)')
set_key(p, 'builtInExtensionsEnabledWithAutoUpdates', [],
        'builtInExtensionsEnabledWithAutoUpdates (empty)')
set_key(p, 'sessionsWindowAllowedExtensions', [],
        'sessionsWindowAllowedExtensions (empty)')
set_key(p, 'copilotVersions', {}, 'copilotVersions (empty)')
set_key(p, 'agentSdks', {}, 'agentSdks (empty)')
set_key(p, 'dictationRuntime', {}, 'dictationRuntime (empty)')
set_key(p, 'voiceWsUrl', '', 'voiceWsUrl (empty)')
set_key(p, 'aiConfig', {}, 'aiConfig (empty)')
drop_key(p, 'aiGeneratedWorkspaceTrust')

ep = p.get('extensionProperties')
if isinstance(ep, dict):
    for k in list(ep.keys()):
        if k.lower() in TARGET_IDS or k.lower() in {
                'github.copilot', 'github.copilot-chat'}:
            drop_key(ep, k, 'extensionProperties.' + k)

for key in ('extensionsForceVersionByQuality',
            'extensionsEnabledWithApiProposalVersion'):
    if isinstance(p.get(key), list):
        before = p[key]
        after = [x for x in before
                 if not (isinstance(x, str) and x.lower() in TARGET_IDS)]
        if len(after) != len(before):
            p[key] = after
            changes.append(f'filter {key} (-{len(before) - len(after)})')

if isinstance(p.get('extensionRecommendations'), dict):
    for k in list(p['extensionRecommendations'].keys()):
        if k.lower() in TARGET_IDS or (
                aggressive and k.lower() == 'ms-toolsai.prompty'):
            drop_key(p['extensionRecommendations'], k,
                     'extensionRecommendations.' + k)

if isinstance(p.get('languageExtensionTips'), list):
    before = p['languageExtensionTips']
    after = [x for x in before
             if not (isinstance(x, str) and x.lower() in TARGET_IDS)]
    if len(after) != len(before):
        p['languageExtensionTips'] = after
        changes.append(f'filter languageExtensionTips (-{len(before) - len(after)})')

if isinstance(p.get('remoteDefaultExtensionsIfInstalledLocally'), list):
    before = p['remoteDefaultExtensionsIfInstalledLocally']
    after = [x for x in before
             if not (isinstance(x, str) and x.lower() in TARGET_IDS)]
    if len(after) != len(before):
        p['remoteDefaultExtensionsIfInstalledLocally'] = after
        changes.append('filter remoteDefaultExtensionsIfInstalledLocally '
                       f'(-{len(before) - len(after)})')

if isinstance(p.get('trustedExtensionAuthAccess'), dict):
    tea = p['trustedExtensionAuthAccess']
    for k in list(tea.keys()):
        if k.lower().startswith('__github.copilot'):
            drop_key(tea, k, 'trustedExtensionAuthAccess.' + k)
    for k, v in list(tea.items()):
        if isinstance(v, list):
            after = [x for x in v
                     if not (isinstance(x, str) and x.lower() in TARGET_IDS)]
            if len(after) != len(v):
                tea[k] = after
                changes.append(
                    f'filter trustedExtensionAuthAccess.{k} (-{len(v) - len(after)})')

if isinstance(p.get('inheritAuthAccountPreference'), dict):
    for k in list(p['inheritAuthAccountPreference'].keys()):
        if k.lower() in TARGET_IDS:
            drop_key(p['inheritAuthAccountPreference'], k,
                     'inheritAuthAccountPreference.' + k)

if isinstance(p.get('extensionConfigurationPolicy'), dict):
    for k in list(p['extensionConfigurationPolicy'].keys()):
        if k.lower().startswith('github.copilot'):
            drop_key(p['extensionConfigurationPolicy'], k,
                     'extensionConfigurationPolicy.' + k)

if isinstance(p.get('extensionEnabledApiProposals'), dict):
    for k in list(p['extensionEnabledApiProposals'].keys()):
        if k.lower() in TARGET_IDS:
            drop_key(p['extensionEnabledApiProposals'], k,
                     'extensionEnabledApiProposals.' + k)

if isinstance(p.get('builtInExtensions'), list):
    before = p['builtInExtensions']
    after = [
        x for x in before
        if not (isinstance(x, dict)
                and str(x.get('name', '')).lower()
                in TARGET_IDS | {'typescriptteam.jsts-chat-features'})
    ]
    if len(after) != len(before):
        p['builtInExtensions'] = after
        changes.append(f'filter builtInExtensions (-{len(before) - len(after)})')

if aggressive and isinstance(p.get('extensionsGallery'), dict):
    eg = p['extensionsGallery']
    if isinstance(eg.get('accessSKUs'), list):
        before = eg['accessSKUs']
        after = [x for x in before
                 if not (isinstance(x, str) and x.lower().startswith('copilot_'))]
        if len(after) != len(before):
            eg['accessSKUs'] = after
            changes.append(
                f'filter extensionsGallery.accessSKUs (-{len(before) - len(after)})')

# Keep checksums consistent with the files that remain.  The original values
# are base64 SHA-256 without '=' padding, so strip padding here too.
if isinstance(p.get('checksums'), dict):
    ck = p['checksums']
    for k in list(ck.keys()):
        if k.startswith('vs/sessions/'):
            drop_key(ck, k, 'checksums.' + k)
    css_rel = 'vs/workbench/workbench.desktop.main.css'
    css_abs = os.path.join(app_dir, 'out', css_rel)
    if css_rel in ck and os.path.isfile(css_abs):
        with open(css_abs, 'rb') as f:
            digest = base64.b64encode(
                hashlib.sha256(f.read()).digest()).decode().rstrip('=')
        if ck[css_rel] != digest:
            ck[css_rel] = digest
            changes.append('update checksums.' + css_rel)

print(f'product.json: {len(changes)} change(s)')
for c in changes[:80]:
    print('  ' + c)
if len(changes) > 80:
    print(f'  ... and {len(changes) - 80} more')
if not dry:
    with open(path, 'w', encoding='utf-8') as f:
        json.dump(p, f, indent=2, ensure_ascii=False)
        f.write('\n')
PY
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 8. Report / sign
# ---------------------------------------------------------------------------
info ""
if (( APPLY )); then
  APP_KB_AFTER=$(size_kb "$APP")
  APP_KB_AFTER=${APP_KB_AFTER:-0}
  SAVED_KB=$(( APP_KB_BEFORE - APP_KB_AFTER ))
  (( SAVED_KB < 0 )) && SAVED_KB=0
  info "== done =="
  info "app size: $(human_kb "$APP_KB_BEFORE") -> $(human_kb "$APP_KB_AFTER")"
  info "reclaimed: $(human_kb "$SAVED_KB")"
  report_asar

  if (( RESIGN )); then
    if [[ "$(uname -s)" != "Darwin" ]]; then
      warn "--resign is only useful on macOS; skipped"
    elif [[ "${APP_BUNDLE:e}" != "app" ]]; then
      warn "could not locate a .app bundle around $CONTENTS; skipped codesign"
    elif ! command -v codesign >/dev/null 2>&1; then
      warn "codesign not found; skipped"
    else
      info "ad-hoc signing: $APP_BUNDLE"
      codesign --force --deep --sign - "$APP_BUNDLE" \
        || warn "codesign failed; the app may need manual signing"
    fi
  else
    info "note: the existing code signature is now invalid."
    info "      On macOS, re-sign with: codesign --force --deep --sign - \"$APP_BUNDLE\""
  fi
else
  info "dry run: would reclaim about $(human_kb "$TOTAL_KB")"
  info "re-run with --apply to make changes."
fi
