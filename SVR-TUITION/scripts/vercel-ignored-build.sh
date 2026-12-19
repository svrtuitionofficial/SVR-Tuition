#!/usr/bin/env bash
# Vercel Git Ignored Build Step helper.
# Vercel convention: exit 0 = SKIP build, exit 1 = PROCEED with build.
#
# Usage in Vercel Project Settings -> Git -> Ignored Build Step:
# - On production project (svr-tuition-app): set VERCEL_DISABLE_GIT_AUTODEPLOY=1
#   so Git pushes/merges never bypass CI promotion; deploys happen only via
#   promote-to-production.yml (`vercel deploy --prebuilt --prod`).
# - Even without VERCEL_DISABLE_GIT_AUTODEPLOY=1, Preview builds on svr-tuition-app
#   are skipped when VERCEL_BLOCK_PREVIEW=1.
# - On dedicated staging project: set VERCEL_STAGING_BRANCH=staging so only
#   the staging branch triggers builds.

set -euo pipefail

if [ "${VERCEL_DISABLE_GIT_AUTODEPLOY:-0}" = "1" ]; then
  echo "Skipping Git-triggered Vercel build (VERCEL_DISABLE_GIT_AUTODEPLOY=1; promote via CI workflow)."
  exit 0
fi

if [ "${VERCEL_BLOCK_PREVIEW:-0}" = "1" ] && [ "${VERCEL_ENV:-}" = "preview" ]; then
  echo "Skipping Preview build on production Vercel project (VERCEL_BLOCK_PREVIEW=1)."
  exit 0
fi

if [ -n "${VERCEL_STAGING_BRANCH:-}" ] && [ "${VERCEL_GIT_COMMIT_REF:-}" != "${VERCEL_STAGING_BRANCH}" ]; then
  echo "Skipping staging build for branch '${VERCEL_GIT_COMMIT_REF:-}' (only '${VERCEL_STAGING_BRANCH}' builds here)."
  exit 0
fi

exit 1
