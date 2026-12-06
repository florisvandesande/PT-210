#!/bin/zsh
set -euo pipefail

support_dir="$HOME/Library/Application Support/PT-210 Print"
workflow="$HOME/Library/Services/Print to PT-210.workflow"

if [[ -e "$workflow" ]]; then
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$workflow/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$bundle_id" != "nl.florisvandesande.pt210print.services" ]]; then
        print -u2 -- "PT-210 Services: refusing to remove a workflow that is not this project's action."
        exit 1
    fi
    /bin/rm -rf -- "$workflow"
fi

/bin/rm -f -- "$support_dir/pt210print" "$support_dir/pt210print-services.sh" "$support_dir/pt210-markdown-to-html.py"
print -- "Removed the PT-210 Services action and its helper files."
