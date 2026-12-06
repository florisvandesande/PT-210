#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
repository_root="${script_dir:h}"
support_dir="$HOME/Library/Application Support/PT-210 Print"
services_dir="$HOME/Library/Services"
workflow_source="$script_dir/pt210print-services.workflow"
workflow_target="$services_dir/Print to PT-210.workflow"
workflow_info="$workflow_source/Contents/Info.plist"

if [[ ! -f "$workflow_info" || ! -x "$script_dir/pt210print-services.sh" || ! -x "$script_dir/pt210print" || ! -x "$script_dir/pt210-markdown-to-html.py" ]]; then
    print -u2 -- "PT-210 Services: required project files are missing."
    exit 1
fi
if [[ ! -x "/usr/bin/python3" ]]; then
    print -u2 -- "PT-210 Services: /usr/bin/python3 is required for Markdown formatting. Install Apple's Xcode Command Line Tools."
    exit 1
fi

/bin/mkdir -p "$support_dir" "$services_dir"
/usr/bin/install -m 755 "$script_dir/pt210print" "$support_dir/pt210print"
/usr/bin/install -m 755 "$script_dir/pt210print-services.sh" "$support_dir/pt210print-services.sh"
/usr/bin/install -m 755 "$script_dir/pt210-markdown-to-html.py" "$support_dir/pt210-markdown-to-html.py"

if [[ -e "$workflow_target" ]]; then
    existing_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$workflow_target/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$existing_id" != "nl.florisvandesande.pt210print.services" ]]; then
        print -u2 -- "PT-210 Services: a different workflow already uses '$workflow_target'; move it before installing."
        exit 1
    fi
    /bin/rm -rf -- "$workflow_target"
fi

/usr/bin/ditto "$workflow_source" "$workflow_target"
print -- "Installed Print to PT-210 in $workflow_target"
print -- "Quit and reopen Byword or Drafts if the action is not shown yet."
