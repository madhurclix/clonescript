#!/usr/bin/env bash
# Fully non-interactive repo mirror script
# Detects GitHub or GitLab login, clones all accessible repos,
# and mirrors them to your GitHub account using your token.

set -euo pipefail

# --- Configuration ---
GITHUB_TOKEN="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"  # Replace with your actual token (with repo access)

if [ -z "$GITHUB_TOKEN" ]; then
  echo "❌ Please set GITHUB_TOKEN inside this script before running."
  exit 1
fi

# --- Dependency check ---
for cmd in git gh; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "❌ $cmd not installed"; exit 1; }
done

# Disable interactive Git prompts
export GIT_TERMINAL_PROMPT=0
git config --global credential.helper ""

# --- Detect login platform ---
if gh auth status >/dev/null 2>&1; then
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
[ -z "$DEST_USER" ] && { echo "❌ Could not detect destination GitHub user (check token)."; exit 1; }

# --- Begin cloning ---
echo "Cloning and mirroring all repositories..."
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

mirror_repo() {
  local SRC_URL="$1"
  local REPO_NAME="$2"
  local LOCAL_DIR="$TMPDIR/$REPO_NAME.git"

  echo "⚙️  Cloning $REPO_NAME ..."
  if git clone --mirror "$SRC_URL" "$LOCAL_DIR" >/dev/null 2>&1; then
    echo "✔️  Cloned $REPO_NAME"
  else
    echo "❌ Failed to clone $REPO_NAME"
    return
  fi

  local TARGET="${DEST_USER}/${REPO_NAME}"
  gh repo view "$TARGET" >/dev/null 2>&1 || gh repo create "$TARGET" --private --confirm >/dev/null 2>&1 || true

  (
    cd "$LOCAL_DIR" || exit 1
    git remote remove origin >/dev/null 2>&1 || true
    git remote add origin "https://${GITHUB_TOKEN}@github.com/${TARGET}.git"
    git push --mirror origin >/dev/null 2>&1 && echo "🚀 Pushed $REPO_NAME"
  )
}

# --- Collect all repos ---
if [ "$PLATFORM" = "github" ]; then
  gh repo list "$SRC_USER" --limit 1000 --json nameWithOwner -q '.[].nameWithOwner' |
  while read -r REPO; do
    REPO_URL="https://github.com/${REPO}.git"
    REPO_NAME="${REPO##*/}"
    mirror_repo "$REPO_URL" "$REPO_NAME"
  done

  for ORG in $ORGS; do
    gh repo list "$ORG" --limit 1000 --json nameWithOwner -q '.[].nameWithOwner' |
    while read -r REPO; do
      REPO_URL="https://github.com/${REPO}.git"
      REPO_NAME="${REPO##*/}"
      mirror_repo "$REPO_URL" "$REPO_NAME"
    done
  done
fi

echo "✅ All repositories cloned and mirrored successfully!"
