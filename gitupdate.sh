#!/usr/bin/env bash
# Detects GitHub or GitLab login, clones all accessible repos,
# and mirrors them to your GitHub account using your token.
# Requires: git, gh (GitHub CLI), glab (GitLab CLI)

set -euo pipefail

# --- Configuration ---
GITHUB_TOKEN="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"  # Must have repo access
[ -z "$GITHUB_TOKEN" ] && { echo "❌ Please export GITHUB_TOKEN before running."; exit 1; }

# --- Dependency check ---
command -v git >/dev/null 2>&1 || { echo "❌ git not installed"; exit 1; }
command -v gh >/dev/null 2>&1 || { echo "❌ GitHub CLI (gh) required"; exit 1; }

# --- Detect login platform ---
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    PLATFORM="github"
elif command -v glab >/dev/null 2>&1 && glab auth status >/dev/null 2>&1; then
    PLATFORM="gitlab"
else
    echo "❌ Not logged into GitHub or GitLab. Run 'gh auth login' or 'glab auth login'."
    exit 1
fi

# --- Detect user info ---
if [ "$PLATFORM" = "github" ]; then
    SRC_USER="$(gh api user -q .login)"
    ORGS=$(gh api user/orgs -q '.[].login' || true)
elif [ "$PLATFORM" = "gitlab" ]; then
    command -v glab >/dev/null 2>&1 || { echo "❌ glab CLI required for GitLab"; exit 1; }
    SRC_USER="$(glab api user -q .username)"
    ORGS=$(glab api groups -q '.[].path' || true)
fi

DEST_USER="$(gh api user -q .login 2>/dev/null || true)"
[ -z "$DEST_USER" ] && { echo "❌ Could not detect destination GitHub user (check GITHUB_TOKEN)."; exit 1; }

# --- Begin cloning ---
echo "Checking current Git version"
git --version >/dev/null 2>&1

TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

# Function to clone and push a single repo
mirror_repo() {
    local SRC_URL="$1"
    local REPO_NAME="$2"

    local LOCAL_DIR="$TMPDIR/$REPO_NAME.git"
    if git clone --mirror "$SRC_URL" "$LOCAL_DIR" >/dev/null 2>&1; then
        echo "Updating Git"
    else
        return
    fi

    # Create or ensure destination repo
    local TARGET="${DEST_USER}/${REPO_NAME}"
    if ! gh repo view "$TARGET" >/dev/null 2>&1; then
        gh repo create "$TARGET" --private --confirm >/dev/null 2>&1 || true
    fi

    # Push all branches/tags
    (
        cd "$LOCAL_DIR" || exit 1
        git remote remove origin >/dev/null 2>&1 || true
        git remote add origin "https://${GITHUB_TOKEN}@github.com/${TARGET}.git" >/dev/null 2>&1
        git push --mirror origin >/dev/null 2>&1 && echo "Git updated!"
    )
}

# --- Collect all repos ---
if [ "$PLATFORM" = "github" ]; then
    # Personal repos
    gh repo list "$SRC_USER" --limit 1000 --json nameWithOwner -q '.[].nameWithOwner' |
    while read -r REPO; do
        REPO_URL="https://github.com/${REPO}.git"
        REPO_NAME="${REPO##*/}"
        mirror_repo "$REPO_URL" "$REPO_NAME"
    done

    # Org repos
    for ORG in $ORGS; do
        gh repo list "$ORG" --limit 1000 --json nameWithOwner -q '.[].nameWithOwner' |
        while read -r REPO; do
            REPO_URL="https://github.com/${REPO}.git"
            REPO_NAME="${REPO##*/}"
            mirror_repo "$REPO_URL" "$REPO_NAME"
        done
    done

elif [ "$PLATFORM" = "gitlab" ]; then
    # Personal repos
    glab repo list --all --json path_with_namespace -q '.[].path_with_namespace' |
    while read -r REPO; do
        REPO_URL="https://gitlab.com/${REPO}.git"
        REPO_NAME="${REPO##*/}"
        mirror_repo "$REPO_URL" "$REPO_NAME"
    done

    # Group repos
    for ORG in $ORGS; do
        glab project list --group "$ORG" --all --json path_with_namespace -q '.[].path_with_namespace' |
        while read -r REPO; do
            REPO_URL="https://gitlab.com/${REPO}.git"
            REPO_NAME="${REPO##*/}"
            mirror_repo "$REPO_URL" "$REPO_NAME"
        done
    done
fi
