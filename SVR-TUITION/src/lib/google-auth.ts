import { JWT, OAuth2Client } from 'google-auth-library'
import { getConfiguredSpreadsheetId } from './google-config'
import { isStaging, isStagingGoogleSyncEnabled, StagingConfigurationError } from '@/lib/staging-guard'

export function hasGoogleServiceAccountConfig(): boolean {
  if (isStaging() && !isStagingGoogleSyncEnabled()) return false
  return !!(
    process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL &&
    process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY
  )
}

export function getGoogleAuth(scopes: string[]) {
  if (isStaging() && !isStagingGoogleSyncEnabled()) {
    throw new StagingConfigurationError([
      'Google Drive/Sheets calls are disabled in staging unless STAGING_ALLOW_GOOGLE_SYNC=true with isolated staging IDs',
    ])
  }

  const email = process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL
  const key = (process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY || '').replace(/\\n/g, '\n')

  if (!email || !key) {
    throw new Error('Google credentials not configured. Set GOOGLE_SERVICE_ACCOUNT_EMAIL and GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY in .env.local')
  }

  return new JWT({
    email,
    key,
    scopes,
  })
}

export function hasGoogleDriveOAuthConfig(): boolean {
  if (isStaging() && !isStagingGoogleSyncEnabled()) return false
  return !!(
    process.env.GOOGLE_DRIVE_OAUTH_CLIENT_ID &&
    process.env.GOOGLE_DRIVE_OAUTH_CLIENT_SECRET &&
    process.env.GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN
  )
}

function getGoogleDriveOAuthAuth(scopes: string[]) {
  if (isStaging() && !isStagingGoogleSyncEnabled()) {
    throw new StagingConfigurationError([
      'Google Drive OAuth calls are disabled in staging unless STAGING_ALLOW_GOOGLE_SYNC=true',
    ])
  }

  const clientId = process.env.GOOGLE_DRIVE_OAUTH_CLIENT_ID
  const clientSecret = process.env.GOOGLE_DRIVE_OAUTH_CLIENT_SECRET
  const refreshToken = process.env.GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN
  const redirectUri = process.env.GOOGLE_DRIVE_OAUTH_REDIRECT_URI || 'https://developers.google.com/oauthplayground'

  if (!clientId || !clientSecret || !refreshToken) {
    throw new Error(
      'Google Drive OAuth credentials not configured. Set GOOGLE_DRIVE_OAUTH_CLIENT_ID, GOOGLE_DRIVE_OAUTH_CLIENT_SECRET, and GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN in .env.local'
    )
  }

  const oauth2Client = new OAuth2Client(clientId, clientSecret, redirectUri)
  oauth2Client.setCredentials({
    refresh_token: refreshToken,
    scope: scopes.join(' '),
  })

  return oauth2Client
}

/**
 * Drive auth resolution priority:
 * 1. OAuth user credentials (recommended for My Drive uploads)
 * 2. Service account credentials
 */
export function getGoogleDriveAuth(scopes: string[]) {
  if (hasGoogleDriveOAuthConfig()) {
    return getGoogleDriveOAuthAuth(scopes)
  }

  return getGoogleAuth(scopes)
}

export function isGoogleConfigured(): boolean {
  if (isStaging() && !isStagingGoogleSyncEnabled()) return false
  const spreadsheetId = getConfiguredSpreadsheetId()

  return !!(
    process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL &&
    process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY &&
    spreadsheetId
  )
}

export function isDriveConfigured(): boolean {
  if (isStaging() && !isStagingGoogleSyncEnabled()) return false
  return hasGoogleDriveOAuthConfig() || hasGoogleServiceAccountConfig()
}
