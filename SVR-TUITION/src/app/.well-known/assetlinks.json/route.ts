import { NextResponse } from 'next/server'
import { isStaging } from '@/lib/staging-guard'

export const dynamic = 'force-dynamic'

const PROD_FINGERPRINTS = [
  'EE:D8:9D:C6:3A:58:A5:3B:0D:7E:EA:B1:37:46:C9:F6:75:8A:3C:F6:99:05:2E:BB:09:2D:2C:D4:11:F9:9A:19',
  'ED:D2:F3:17:57:FB:D5:BA:CC:7D:0D:D9:55:65:F2:13:EE:D0:A9:AE:06:0E:B0:52:5F:06:05:8C:DC:B8:F3:1A',
  '87:50:83:C5:EA:7C:AC:FC:41:D7:F7:57:1F:2A:B6:C5:2B:D3:F7:07:3B:1C:85:C3:D9:27:F3:71:BC:8C:B8:00',
]

export async function GET() {
  const staging = isStaging()
  const stagingFingerprints = (process.env.STAGING_ANDROID_SHA256_FINGERPRINTS ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)

  const assetLinks = [
    {
      relation: ['delegate_permission/common.handle_all_urls'],
      target: {
        namespace: 'android_app',
        package_name: staging ? 'com.svrtuition.app.staging' : 'com.svrtuition.app',
        sha256_cert_fingerprints: staging ? stagingFingerprints : PROD_FINGERPRINTS,
      },
    },
  ]

  return NextResponse.json(assetLinks, {
    status: 200,
    headers: {
      'Content-Type': 'application/json',
      'Cache-Control': staging ? 'no-store' : 'public, max-age=86400',
    },
  })
}
