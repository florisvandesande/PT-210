#!/bin/zsh
set -euo pipefail

application_support="$HOME/Library/Application Support/PT-210 Print"
cli="$application_support/pt210print"
markdown_converter="$application_support/pt210-markdown-to-html.py"
input_file="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/pt210print-service-input.XXXXXX")"
plain_text_file="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/pt210print-service-plain.XXXXXX")"
normalized_text_file="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/pt210print-service-normalized.XXXXXX")"
html_file="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/pt210print-service-html.XXXXXX")"
result_file="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/pt210print-service-result.XXXXXX")"
trap ' /bin/rm -f -- "$input_file" "$plain_text_file" "$normalized_text_file" "$html_file" "$result_file" ' EXIT

show_error() {
    local message="$1"
    /usr/bin/osascript -e "display alert \"PT-210 Print\" message \"$message\"" >/dev/null 2>&1 || true
}

if [[ ! -x "$cli" ]]; then
    show_error "The PT-210 Services action is not installed correctly. Run the installer from the PT-210 printer project."
    exit 3
fi
if [[ ! -x "$markdown_converter" ]]; then
    show_error "The Markdown formatter is missing. Run the PT-210 Services installer again."
    exit 3
fi
if [[ ! -x "/usr/bin/python3" ]]; then
    show_error "Python 3 is required for Markdown formatting. Install Apple's Xcode Command Line Tools and try again."
    exit 3
fi

html_css='body, body p { font-size: 28px !important; } p { margin: 0 0 12px !important; } h1 { font-size: 52px !important; margin: 0 0 12px !important; } h2 { font-size: 44px !important; margin: 0 0 10px !important; } h3 { font-size: 36px !important; margin: 0 0 8px !important; } ul, ol { margin: 0 0 12px !important; padding-left: 28px !important; } li { margin-bottom: 4px !important; }'

print_markdown_as_html() {
    local source_file="$1"
    if ! /usr/bin/python3 "$markdown_converter" < "$source_file" > "$html_file"; then
        show_error "The selected Markdown could not be formatted. Check the selection and try again."
        exit 4
    fi
    if ! "$cli" print --html "$html_file" --css-inline "$html_css" --timeout 3600 --json > "$result_file"; then
        show_error "The formatted selection could not be printed. Check PT-210 Print, Bluetooth, and paper, then try again."
        exit 4
    fi
}

if [[ -d "/Applications/PT210Print.app" ]]; then
    export PT210PRINT_APP_PATH="/Applications/PT210Print.app"
elif [[ -d "$HOME/Applications/PT210Print.app" ]]; then
    export PT210PRINT_APP_PATH="$HOME/Applications/PT210Print.app"
fi

/bin/cat > "$input_file"
input_size="$(/usr/bin/wc -c < "$input_file" | /usr/bin/tr -d '[:space:]')"
if (( input_size == 0 )); then
    show_error "Select some text before choosing Print to PT-210."
    exit 2
fi
if (( input_size > 5 * 1024 * 1024 )); then
    show_error "The selection is larger than the 5 MiB print limit. Select a smaller section."
    exit 2
fi

prefix="$(/usr/bin/head -c 256 "$input_file" | /usr/bin/sed -E 's/^[[:space:]]*//')"
prefix_lower="$(printf '%s' "$prefix" | /usr/bin/tr '[:upper:]' '[:lower:]')"
if [[ "$prefix" == '{\rtf'* ]]; then
    if ! /usr/bin/textutil -convert txt -stdin -stdout -format rtf < "$input_file" > "$plain_text_file"; then
        show_error "The selected rich text could not be read. Try selecting the text again and retry."
        exit 4
    fi
    LC_ALL=C /usr/bin/perl -pe 's/\r\n?/\n/g' "$plain_text_file" > "$normalized_text_file"
    /bin/mv "$normalized_text_file" "$plain_text_file"
    markdown_pattern='^[[:space:]]{0,3}(#{1,6}[[:space:]]|[-*+][[:space:]]|[0-9]+[.)][[:space:]]|\[[ xX]\][[:space:]])|\*\*[^*]+\*\*|__[^_]+__'
    if /usr/bin/grep -Eq "$markdown_pattern" "$plain_text_file"; then
        print_markdown_as_html "$plain_text_file"
    else
        rich_text_css='body { zoom: 2.333333; width: 165px; } p { margin: 0 0 8px !important; } h1 { font-size: 22.3px !important; margin: 0 0 10px !important; } h2 { font-size: 18.9px !important; margin: 0 0 8px !important; } h3 { font-size: 15.4px !important; margin: 0 0 6px !important; }'
        if ! /usr/bin/textutil -convert html -stdin -stdout -format rtf < "$input_file" \
            | "$cli" print --html - --css-inline "$rich_text_css" --timeout 3600 --json > "$result_file"; then
            show_error "The rich-text selection could not be printed. Check PT-210 Print, Bluetooth, and paper, then try again."
            exit 4
        fi
    fi
elif [[ "$prefix_lower" == '<!doctype html'* || "$prefix_lower" == '<html'* ]]; then
    if ! /bin/cat "$input_file" | "$cli" print --html - --css-inline "$html_css" --timeout 3600 --json > "$result_file"; then
        show_error "The formatted selection could not be printed. Check PT-210 Print, Bluetooth, and paper, then try again."
        exit 4
    fi
else
    print_markdown_as_html "$input_file"
fi

/usr/bin/osascript -e 'display notification "Print completed." with title "PT-210 Print"' >/dev/null 2>&1 || true
