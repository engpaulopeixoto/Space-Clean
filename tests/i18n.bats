#!/usr/bin/env bats

load helpers/common

setup_file() {
    mole_test_setup_home i18n-home
}

teardown_file() {
    mole_test_teardown_home
}

@test "i18n catalog is complete and generated files are current" {
    command -v python3 > /dev/null 2>&1 || skip "python3 not available"
    run python3 -I "$PROJECT_ROOT/scripts/i18n_build.py" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"i18n-check-ok"* ]]
}

@test "help is Portuguese by default and English with SPACECLEAN_LANG=en" {
    run env -u SPACECLEAN_LANG HOME="$HOME" "$PROJECT_ROOT/spaceclean" clean --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Uso: sc clean"* ]] || return 1
    [[ "$output" == *"Prévia da limpeza sem fazer alterações"* ]] || return 1

    run env SPACECLEAN_LANG=en HOME="$HOME" "$PROJECT_ROOT/spaceclean" clean --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: sc clean"* ]]
}

@test "language file selects English when SPACECLEAN_LANG is unset" {
    mkdir -p "$HOME/.config/spaceclean"
    echo en > "$HOME/.config/spaceclean/language"
    run env -u SPACECLEAN_LANG HOME="$HOME" "$PROJECT_ROOT/spaceclean" clean --help
    rm -f "$HOME/.config/spaceclean/language"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: sc clean"* ]]
}

@test "mole_t keeps placeholders, backslashes and argument order" {
    # shellcheck disable=SC2016  # the inner bash expands $1
    run env SPACECLEAN_LANG=pt HOME="$HOME" bash -c '
        source "$1/lib/core/i18n.sh"
        mole_t "  %s%s%s Trash · emptied, %s" "<" "*" ">" "3 items"
        printf "|"
        mole_t "  %s%s%s %s · would clean" "a\\n" "" "" "x"
    ' _ "$PROJECT_ROOT"
    [ "$status" -eq 0 ]
    [ "$output" = "  <*> Lixeira · esvaziada, 3 items|  a\\n x · seria limpo" ]
}
