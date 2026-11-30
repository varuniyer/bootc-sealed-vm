#!/usr/bin/env bash
set -euo pipefail

# Creates this repository's and the website's CodeCommit repositories while they are missing, outside
# the stack, so the operator can push before the first provision.sh run.

# operator-tools.sh runs this script in the operator-tools image, which supplies every tool it uses.
[ -n "${OPERATOR_TOOLS:-}" ] || \
    exec "$PWD/operator-tools.sh" "./${0##*/}"
source "$PWD/build.env"
source "$PWD/region.sh"

for codecommit_repository in "$REPOSITORY" "$WEBSITE_REPOSITORY"; do
    aws codecommit get-repository --repository-name "$codecommit_repository" >/dev/null 2>&1 || \
        aws codecommit create-repository \
            --repository-name "$codecommit_repository" >/dev/null
done
