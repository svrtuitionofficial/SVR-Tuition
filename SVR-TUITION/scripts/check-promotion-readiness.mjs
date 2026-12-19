import fs from 'node:fs'
import { execFileSync } from 'node:child_process'

const PROD_SUPABASE_REF = 'vgdlqzytxbgphqfkqfyl'
export const ALLOWED_REPOSITORY = 'svrtuitionofficial/SVR-Tuition'
export const STAGING_CI_WORKFLOW_PATH = '.github/workflows/staging-ci.yml'

export function parseArgs(argv) {
  const out = {
    repo: '',
    sourceSha: '',
    expectedBaseSha: '',
    expectedCommitCount: '',
    lastProdTag: '',
    confirmPromote: '',
    confirmDbMigrations: false,
    requireFullSha: false,
    verifyVercelEnv: '',
    prodProjectId: '',
    stagingProjectId: '',
    excludedProjectIds: [],
    requireAutodeployDisabled: false,
    checkEnvJson: '',
    checkCiRuns: '',
    workflowJson: '',
    workflowPath: STAGING_CI_WORKFLOW_PATH,
    workflowId: '',
  }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--repo' && i + 1 < argv.length) out.repo = argv[++i]
    else if (a === '--source-sha' && i + 1 < argv.length) out.sourceSha = argv[++i]
    else if (a === '--expected-base-sha' && i + 1 < argv.length) out.expectedBaseSha = argv[++i]
    else if (a === '--expected-commit-count' && i + 1 < argv.length) out.expectedCommitCount = argv[++i]
    else if (a === '--last-prod-tag' && i + 1 < argv.length) out.lastProdTag = argv[++i]
    else if (a === '--confirm' && i + 1 < argv.length) out.confirmPromote = argv[++i]
    else if (a === '--confirm-db-migrations') out.confirmDbMigrations = true
    else if (a === '--require-full-sha') out.requireFullSha = true
    else if (a === '--verify-vercel-env' && i + 1 < argv.length) out.verifyVercelEnv = argv[++i]
    else if (a === '--prod-project-id' && i + 1 < argv.length) out.prodProjectId = argv[++i]
    else if (a === '--staging-project-id' && i + 1 < argv.length) out.stagingProjectId = argv[++i]
    else if (a === '--excluded-project-ids' && i + 1 < argv.length) {
      out.excludedProjectIds = argv[++i]
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean)
    } else if (a === '--require-autodeploy-disabled') out.requireAutodeployDisabled = true
    else if (a === '--check-env-json' && i + 1 < argv.length) out.checkEnvJson = argv[++i]
    else if (a === '--check-ci-runs' && i + 1 < argv.length) out.checkCiRuns = argv[++i]
    else if (a === '--workflow-json' && i + 1 < argv.length) out.workflowJson = argv[++i]
    else if (a === '--workflow-path' && i + 1 < argv.length) out.workflowPath = argv[++i]
    else if (a === '--workflow-id' && i + 1 < argv.length) out.workflowId = argv[++i]
  }
  return out
}

/**
 * @param {{
 *   repo?: string,
 *   sourceSha: string,
 *   expectedBaseSha?: string,
 *   isDescendantOfBase?: boolean,
 *   commitCount?: number | null,
 *   expectedCommitCount?: string | number | null,
 *   confirmPromote: string,
 *   pendingMigrations?: string[],
 *   confirmDbMigrations?: boolean,
 *   requireFullSha?: boolean,
 * }} params
 */
export function validatePromotionInputs({
  repo = '',
  sourceSha,
  expectedBaseSha = '',
  isDescendantOfBase = true,
  commitCount = null,
  expectedCommitCount = '',
  confirmPromote,
  pendingMigrations = [],
  confirmDbMigrations = false,
  requireFullSha = false,
}) {
  const errors = []
  const shaPattern = requireFullSha ? /^[0-9a-f]{40}$/i : /^[0-9a-f]{7,40}$/i
  const shaHint = requireFullSha ? 'full 40-char git commit SHA' : 'valid git commit SHA (7-40 hex chars)'

  if (repo && repo !== ALLOWED_REPOSITORY) {
    errors.push(
      `Refusing promotion from repository "${repo}" (must be official repository "${ALLOWED_REPOSITORY}").`
    )
  }
  if (confirmPromote !== 'PROMOTE_TO_PRODUCTION') {
    errors.push('Confirmation input must equal "PROMOTE_TO_PRODUCTION"')
  }
  if (typeof sourceSha !== 'string' || !shaPattern.test(sourceSha)) {
    errors.push(`source_sha must be a ${shaHint}`)
  }
  if (expectedBaseSha) {
    if (typeof expectedBaseSha !== 'string' || !shaPattern.test(expectedBaseSha)) {
      errors.push(`expected_base_sha must be a ${shaHint}`)
    } else if (!isDescendantOfBase) {
      errors.push(
        `source_sha (${sourceSha}) does not descend from expected_base_sha (${expectedBaseSha}); refusing to promote divergent history.`
      )
    }
  }
  if (expectedCommitCount !== '' && expectedCommitCount !== undefined && expectedCommitCount !== null) {
    const rawCount = String(expectedCommitCount)
    if (!/^(0|[1-9]\d*)$/.test(rawCount)) {
      errors.push('expected_commit_count must be a non-negative integer')
    } else if (commitCount === null || commitCount === undefined) {
      errors.push('expected_commit_count requires expected_base_sha to count commits safely')
    } else if (commitCount !== Number(rawCount)) {
      errors.push(
        `Commit count mismatch above expected_base_sha: expected ${Number(rawCount)}, found ${commitCount}. Refusing to silently promote unexpected or unrelated changes.`
      )
    }
  }
  if (pendingMigrations.length > 0 && !confirmDbMigrations) {
    errors.push(
      `Pending Supabase migrations detected since comparison base (${pendingMigrations.join(', ')}). Apply them to production Supabase first and pass confirm_db_migrations=true.`
    )
  }
  return { ok: errors.length === 0, errors }
}

/**
 * Verifies Staging CI passed for the exact canonical 40-char commit SHA on the
 * intended workflow definition (.github/workflows/staging-ci.yml) and repository,
 * NOT merely by mutable workflow display name.
 *
 * @param {{
 *   runsPayload: { workflow_runs?: Array<any> },
 *   expectedSha: string,
 *   expectedRepo?: string,
 *   expectedWorkflowPath?: string,
 *   expectedWorkflowId?: number | string | null,
 *   workflowPayload?: { id?: number, path?: string, state?: string } | null,
 * }} params
 */
export function validateStagingCiRuns({
  runsPayload,
  expectedSha,
  expectedRepo = ALLOWED_REPOSITORY,
  expectedWorkflowPath = STAGING_CI_WORKFLOW_PATH,
  expectedWorkflowId = null,
  workflowPayload = null,
}) {
  if (typeof expectedSha !== 'string' || !/^[0-9a-f]{40}$/i.test(expectedSha)) {
    return {
      ok: false,
      matchedRunId: null,
      error: 'expectedSha must be an exact 40-character commit SHA when verifying Staging CI runs.',
    }
  }

  let effectiveWorkflowId = null
  if (workflowPayload) {
    if (workflowPayload.path !== expectedWorkflowPath) {
      return {
        ok: false,
        matchedRunId: null,
        error: `Workflow path mismatch: expected "${expectedWorkflowPath}", got "${workflowPayload.path ?? ''}".`,
      }
    }
    if (workflowPayload.state && workflowPayload.state !== 'active') {
      return {
        ok: false,
        matchedRunId: null,
        error: `Workflow "${expectedWorkflowPath}" is not active (state: "${workflowPayload.state}").`,
      }
    }
    if (!Number.isInteger(workflowPayload.id) || workflowPayload.id <= 0) {
      return {
        ok: false,
        matchedRunId: null,
        error: `Workflow "${expectedWorkflowPath}" lacks a valid numeric workflow id.`,
      }
    }
    effectiveWorkflowId = workflowPayload.id
  } else if (expectedWorkflowId !== null && expectedWorkflowId !== '' && expectedWorkflowId !== undefined) {
    const rawId = String(expectedWorkflowId)
    if (!/^[1-9]\d*$/.test(rawId)) {
      return {
        ok: false,
        matchedRunId: null,
        error: `Invalid workflow_id "${rawId}".`,
      }
    }
    effectiveWorkflowId = Number(rawId)
  }

  const runs = Array.isArray(runsPayload?.workflow_runs) ? runsPayload.workflow_runs : []
  const targetSha = expectedSha.toLowerCase()
  const matched = runs.find((run) => {
    if (!run || typeof run !== 'object') return false
    if (run.path !== expectedWorkflowPath) return false
    if (effectiveWorkflowId !== null && run.workflow_id !== effectiveWorkflowId) return false
    if (typeof run.head_sha !== 'string' || run.head_sha.toLowerCase() !== targetSha) return false
    if (run.status !== 'completed' || run.conclusion !== 'success') return false
    if (run.repository?.full_name && run.repository.full_name !== expectedRepo) return false
    if (run.head_repository?.full_name && run.head_repository.full_name !== expectedRepo) return false
    return true
  })

  if (!matched) {
    return {
      ok: false,
      matchedRunId: null,
      error: `No completed successful run for workflow "${expectedWorkflowPath}"${effectiveWorkflowId !== null ? ` (id=${effectiveWorkflowId})` : ''} on exact SHA ${expectedSha} in ${expectedRepo}.`,
    }
  }

  return { ok: true, matchedRunId: matched.id ?? null, workflowId: matched.workflow_id ?? effectiveWorkflowId }
}

export function validateEnvironmentProtection(envPayload) {
  const rules = Array.isArray(envPayload?.protection_rules) ? envPayload.protection_rules : []
  const reviewerRule = rules.find((r) => r?.type === 'required_reviewers')
  const reviewers = Array.isArray(reviewerRule?.reviewers) ? reviewerRule.reviewers : []
  if (!reviewerRule || reviewers.length === 0) {
    return {
      ok: false,
      error:
        'GitHub "production" environment has no enforced required_reviewers gate. On private repositories, GitHub Team/Enterprise (or public visibility) is required to enforce Environment reviewers and branch rulesets; failing closed.',
    }
  }
  return { ok: true, reviewerCount: reviewers.length }
}

export function parseEnvEntries(content) {
  const out = {}
  for (const rawLine of content.split(/\r?\n/)) {
    const line = rawLine.trim()
    if (!line || line.startsWith('#')) continue
    const eq = line.indexOf('=')
    if (eq <= 0) continue
    const key = line.slice(0, eq).trim()
    let val = line.slice(eq + 1).trim()
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
      val = val.slice(1, -1)
    }
    out[key] = val
  }
  return out
}

/**
 * @param {{
 *   envMap: Record<string, string>,
 *   prodProjectId: string,
 *   stagingProjectId?: string,
 *   excludedProjectIds?: string[],
 *   requireAutodeployDisabled?: boolean,
 * }} params
 */
export function validateVercelProductionEnv({
  envMap,
  prodProjectId,
  stagingProjectId = '',
  excludedProjectIds = [],
  requireAutodeployDisabled = false,
}) {
  const errors = []
  if (!prodProjectId) {
    errors.push('VERCEL_PROJECT_ID is required')
  }
  const blockedIds = new Set([stagingProjectId, ...excludedProjectIds].filter(Boolean))
  if (prodProjectId && blockedIds.has(prodProjectId)) {
    errors.push(
      `VERCEL_PROJECT_ID (${prodProjectId}) matches a staging/excluded Vercel project ID; refusing cross-environment deploy`
    )
  }
  const appEnv = (envMap.APP_ENV || envMap.NEXT_PUBLIC_APP_ENV || '').trim().toLowerCase()
  if (appEnv === 'staging' || appEnv === 'stage' || appEnv === 'preview') {
    errors.push(`Vercel production env has staging flag (${appEnv}); aborting`)
  }
  const sbUrl = (envMap.NEXT_PUBLIC_SUPABASE_URL || '').trim().toLowerCase()
  if (!sbUrl.includes(PROD_SUPABASE_REF)) {
    errors.push('Vercel production NEXT_PUBLIC_SUPABASE_URL does not target production Supabase ref')
  }
  if (requireAutodeployDisabled && envMap.VERCEL_DISABLE_GIT_AUTODEPLOY !== '1') {
    errors.push(
      'Vercel production env lacks VERCEL_DISABLE_GIT_AUTODEPLOY=1 (paired with scripts/vercel-ignored-build.sh or disconnected Git); Git pushes to main could bypass promotion checks.'
    )
  }
  return { ok: errors.length === 0, errors }
}

function getRevisionScope(sourceSha, expectedBaseSha) {
  if (!expectedBaseSha || !/^[0-9a-f]{7,40}$/i.test(expectedBaseSha) || !/^[0-9a-f]{7,40}$/i.test(sourceSha)) {
    return { isDescendantOfBase: true, commitCount: null, commits: [] }
  }
  try {
    execFileSync('git', ['merge-base', '--is-ancestor', expectedBaseSha, sourceSha], { stdio: 'ignore' })
  } catch {
    return { isDescendantOfBase: false, commitCount: null, commits: [] }
  }
  const logOut = execFileSync(
    'git',
    ['rev-list', '--oneline', `${expectedBaseSha}..${sourceSha}`],
    { encoding: 'utf8' }
  ).trim()
  const commits = logOut ? logOut.split(/\r?\n/).filter(Boolean) : []
  return { isDescendantOfBase: true, commitCount: commits.length, commits }
}

function getPendingMigrations(sourceSha, compareRef) {
  if (!compareRef || !/^[0-9a-f]{7,40}$/i.test(sourceSha)) return []
  if (!/^[0-9a-f]{7,40}$/i.test(compareRef) && !/^prod-[A-Za-z0-9._-]+$/.test(compareRef)) {
    return []
  }
  const out = execFileSync(
    'git',
    ['diff', '--name-only', `${compareRef}..${sourceSha}`, '--', 'SVR-TUITION/supabase/migrations'],
    { encoding: 'utf8' }
  ).trim()
  return out ? out.split(/\r?\n/).filter(Boolean) : []
}

function main() {
  const args = parseArgs(process.argv.slice(2))
  if (args.checkEnvJson) {
    if (!fs.existsSync(args.checkEnvJson)) {
      console.error(JSON.stringify({ ok: false, error: `Missing GitHub env JSON file: ${args.checkEnvJson}` }))
      process.exitCode = 1
      return
    }
    const payload = JSON.parse(fs.readFileSync(args.checkEnvJson, 'utf8'))
    const res = validateEnvironmentProtection(payload)
    console.log(JSON.stringify(res, null, 2))
    if (!res.ok) process.exitCode = 1
    return
  }

  if (args.checkCiRuns) {
    if (!fs.existsSync(args.checkCiRuns)) {
      console.error(JSON.stringify({ ok: false, error: `Missing CI runs JSON file: ${args.checkCiRuns}` }))
      process.exitCode = 1
      return
    }
    let workflowPayload = null
    if (args.workflowJson) {
      if (!fs.existsSync(args.workflowJson)) {
        console.error(JSON.stringify({ ok: false, error: `Missing workflow JSON file: ${args.workflowJson}` }))
        process.exitCode = 1
        return
      }
      workflowPayload = JSON.parse(fs.readFileSync(args.workflowJson, 'utf8'))
    }
    const runsPayload = JSON.parse(fs.readFileSync(args.checkCiRuns, 'utf8'))
    const res = validateStagingCiRuns({
      runsPayload,
      expectedSha: args.sourceSha,
      expectedRepo: args.repo || ALLOWED_REPOSITORY,
      expectedWorkflowPath: args.workflowPath || STAGING_CI_WORKFLOW_PATH,
      expectedWorkflowId: args.workflowId || null,
      workflowPayload,
    })
    console.log(JSON.stringify(res, null, 2))
    if (!res.ok) process.exitCode = 1
    return
  }

  if (args.verifyVercelEnv) {
    if (!fs.existsSync(args.verifyVercelEnv)) {
      console.error(JSON.stringify({ ok: false, errors: [`Missing pulled Vercel env file: ${args.verifyVercelEnv}`] }))
      process.exitCode = 1
      return
    }
    const envMap = parseEnvEntries(fs.readFileSync(args.verifyVercelEnv, 'utf8'))
    const res = validateVercelProductionEnv({
      envMap,
      prodProjectId: args.prodProjectId,
      stagingProjectId: args.stagingProjectId,
      excludedProjectIds: args.excludedProjectIds,
      requireAutodeployDisabled: args.requireAutodeployDisabled,
    })
    console.log(JSON.stringify(res, null, 2))
    if (!res.ok) process.exitCode = 1
    return
  }

  const scope = getRevisionScope(args.sourceSha, args.expectedBaseSha)
  const compareRef = args.lastProdTag || args.expectedBaseSha
  const pendingMigrations = scope.isDescendantOfBase ? getPendingMigrations(args.sourceSha, compareRef) : []
  const result = validatePromotionInputs({
    repo: args.repo,
    sourceSha: args.sourceSha,
    expectedBaseSha: args.expectedBaseSha,
    isDescendantOfBase: scope.isDescendantOfBase,
    commitCount: scope.commitCount,
    expectedCommitCount: args.expectedCommitCount,
    confirmPromote: args.confirmPromote,
    pendingMigrations,
    confirmDbMigrations: args.confirmDbMigrations,
    requireFullSha: args.requireFullSha,
  })
  console.log(
    JSON.stringify(
      {
        ...result,
        commitCount: scope.commitCount,
        commits: scope.commits,
        pendingMigrations,
      },
      null,
      2
    )
  )
  if (!result.ok) process.exitCode = 1
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith('check-promotion-readiness.mjs')) {
  main()
}
