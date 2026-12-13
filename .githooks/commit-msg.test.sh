#!/bin/sh
# What .githooks/commit-msg refuses and what it lets through, a message each. Run it after a
# change to the hook: it prints the messages the hook decided wrongly, and fails if there is one.
set -eu

hook=$(dirname "$0")/commit-msg
wrong=0
file=$(mktemp)
trap 'rm -f "$file"' EXIT

seventy_two=$(printf '%072d' 0)

expect() {
    printf '%b\n' "$2" >"$file"
    "$hook" "$file" 2>/dev/null && got=passed || got=refused
    [ "$got" = "$1" ] && return 0
    printf '%s, not %s: %s\n' "$got" "$1" "$2"
    wrong=$((wrong + 1))
}

# A subject, alone or with a body after an empty line.
expect passed 'A subject'
expect passed 'A subject\n\nA body.'
expect passed 'A subject\n\nA body.\nIts second line.\n\nA second paragraph.'
expect passed '\nA subject\n\nA body.'

# A body that starts on the line after the subject.
expect refused 'A subject\nA body.'
expect refused 'A subject\nA body.\n\nA second paragraph.'

# A subject's length, in characters, not bytes.
expect passed "$seventy_two"
expect refused "${seventy_two}0"
expect passed "A target shows a view and goes on over it: “over” éééééééééééééééééééééé"
expect refused "A target shows a view and goes on over it: “over” ééééééééééééééééééééééé"

# No message.
expect refused ''
expect refused '# Please enter the commit message for your changes.'

# What git writes by itself.
expect passed 'fixup! A subject\nA body.'
expect passed 'squash! A subject'
expect passed "Merge branch 'step' into main\nits second line"
expect passed "Revert \"${seventy_two}0\""

# The comments git puts under a message in an editor.
expect passed 'A subject\n# Please enter the commit message for your changes.'
expect passed 'A subject\n\nA body.\n\n# Please enter the commit message for your changes.'

[ "$wrong" -eq 0 ] || exit 1
