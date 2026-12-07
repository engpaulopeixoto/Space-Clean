#!/bin/bash

# i18n: mole_tr/mole_t, with an English fallback when sourced without its directory
declare -F mole_tr > /dev/null 2>&1 || source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/i18n.sh" 2> /dev/null || {
    mole_tr() { printf '%s' "$1"; }
    mole_t() {
        local f="${1//\\/\\\\}"
        shift
        # shellcheck disable=SC2059 # the format is the translated message
        printf -- "$f" "$@"
    }
}
show_clean_help() {
    echo "$(mole_tr 'Usage: sc clean [OPTIONS]')"
    echo ""
    echo "$(mole_tr 'Clean up disk space by removing caches, logs, temporary files, and app leftovers from already-uninstalled apps.')"
    echo ""
    echo "$(mole_tr 'Options:')"
    echo "$(mole_tr '  --dry-run, -n     Preview cleanup without making changes')"
    echo "$(mole_tr '  --external PATH   Clean OS metadata from a mounted external volume')"
    echo "$(mole_tr '  --whitelist       Manage protected paths')"
    echo "$(mole_tr '  --debug           Show detailed operation logs')"
    echo "$(mole_tr '  -h, --help        Show this help message')"
}

show_installer_help() {
    echo "$(mole_tr 'Usage: sc installer [OPTIONS]')"
    echo ""
    echo "$(mole_tr 'Find and remove installer files (.dmg, .pkg, .iso, .xip, .zip).')"
    echo ""
    echo "$(mole_tr 'Options:')"
    echo "$(mole_tr '  --dry-run         Preview installer cleanup without making changes')"
    echo "$(mole_tr '  --debug           Show detailed operation logs')"
    echo "$(mole_tr '  -h, --help        Show this help message')"
}

show_optimize_help() {
    echo "$(mole_tr 'Usage: sc optimize [OPTIONS]')"
    echo ""
    echo "$(mole_tr 'Refresh system caches and services, repair safe maintenance issues.')"
    echo ""
    echo "$(mole_tr 'Options:')"
    echo "$(mole_tr '  --dry-run, -n     Preview optimization without making changes')"
    echo "$(mole_tr '  --whitelist       Manage protected items')"
    echo "$(mole_tr '  --debug           Show detailed operation logs')"
    echo "$(mole_tr '  -h, --help        Show this help message')"
}

show_touchid_help() {
    echo "$(mole_tr 'Usage: sc touchid [COMMAND]')"
    echo ""
    echo "$(mole_tr 'Configure Touch ID for sudo authentication.')"
    echo ""
    echo "Commands:"
    echo "$(mole_tr '  enable            Enable Touch ID for sudo')"
    echo "$(mole_tr '  disable           Disable Touch ID for sudo')"
    echo "$(mole_tr '  status            Show current Touch ID status')"
    echo ""
    echo "$(mole_tr 'Options:')"
    echo "$(mole_tr '  --dry-run         Preview Touch ID changes without modifying sudo config')"
    echo "$(mole_tr '  -h, --help        Show this help message')"
    echo ""
    echo "$(mole_tr 'If no command is provided, an interactive menu is shown.')"
}

show_uninstall_help() {
    echo "$(mole_tr 'Usage: sc uninstall [OPTIONS] [APP_NAME ...]')"
    echo ""
    echo "$(mole_tr 'Interactively remove applications and their leftover files.')"
    echo "$(mole_tr 'Optionally specify one or more app names to uninstall directly.')"
    echo "$(mole_tr 'For leftovers from apps that are already gone, use sc clean.')"
    echo ""
    echo "$(mole_tr 'Examples:')"
    echo "$(mole_tr '  sc uninstall                   Open interactive app selector')"
    echo "$(mole_tr '  sc uninstall slack             Uninstall Slack')"
    echo "$(mole_tr '  sc uninstall slack zoom        Uninstall Slack and Zoom')"
    echo "$(mole_tr '  sc uninstall --dry-run slack   Preview Slack uninstallation')"
    echo "$(mole_tr '  sc uninstall --with-data slack Uninstall Slack with its data selected')"
    echo "$(mole_tr '  sc uninstall --list            Show installed apps and the names sc uninstall accepts')"
    echo ""
    echo "$(mole_tr 'Options:')"
    echo "$(mole_tr '  --list            List installed apps with the exact name sc uninstall accepts')"
    echo "$(mole_tr '  --dry-run         Preview app uninstallation without making changes')"
    echo "$(mole_tr '  --permanent       Bypass macOS Trash and rm -rf immediately')"
    echo "$(mole_tr '  --with-data       Start with all personal data selected; press D to keep any')"
    echo "$(mole_tr '  --keep-data       Start with no personal data selected; press D to choose')"
    echo "$(mole_tr '  --select-data=FILE Start with exactly the personal data listed in FILE selected')"
    echo "$(mole_tr '  --whitelist       Not supported for uninstall (use clean/optimize)')"
    echo "$(mole_tr '  --debug           Show detailed operation logs')"
    echo "$(mole_tr '  -h, --help        Show this help message')"
    echo ""
    echo "$(mole_tr 'By default, uninstalled files go to the macOS Trash so they can be')"
    echo "$(mole_tr 'recovered. Use --permanent to skip the Trash step.')"
}
