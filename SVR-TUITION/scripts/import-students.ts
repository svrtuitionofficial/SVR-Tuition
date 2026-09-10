/**
 * Student Import Script for SVR Tuition
 * 
 * This script imports students from a CSV file into Supabase.
 * Students are created with email confirmation disabled, so they can login immediately.
 * 
 * CSV Format Expected:
 * full_name,email
 * John Doe,john@example.com
 * Jane Smith,jane@example.com
 * 
 * IMPORTANT: Run this script with Node.js after setting up environment variables
 * 
 * Usage:
 * 1. Place your CSV file as 'students.csv' in the same folder as this script
 * 2. Set your SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in .env.local
 * 3. Run: npx tsx scripts/import-students.ts
 */

import { createClient } from '@supabase/supabase-js'
import * as fs from 'fs'
import * as path from 'path'

// You need the SERVICE_ROLE_KEY (not anon key) for admin operations
const SUPABASE_URL = process.env.NEXT_PUBLIC_SUPABASE_URL || ''
const SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || ''

if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
  console.error('❌ Missing environment variables!')
  console.error('Please set NEXT_PUBLIC_SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY')
  process.exit(1)
}

// Create admin client with service role key
const supabaseAdmin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: {
    autoRefreshToken: false,
    persistSession: false
  }
})

interface StudentCSV {
  full_name: string
  email: string
}

// Default password for all imported students - THEY SHOULD CHANGE THIS ON FIRST LOGIN
const DEFAULT_PASSWORD = 'SVRTuition@2026'

async function parseCSV(filePath: string): Promise<StudentCSV[]> {
  const content = fs.readFileSync(filePath, 'utf-8')
  const lines = content.trim().split('\n')
  
  // Skip header row
  const dataLines = lines.slice(1)
  
  return dataLines.map(line => {
    // Handle CSV with possible quoted values
    const match = line.match(/^"?([^",]*)"?,\s*"?([^",]*)"?$/) 
      || line.split(',')
    
    if (Array.isArray(match) && match.length >= 2) {
      const [, name, email] = match.length === 3 ? match : ['', match[0], match[1]]
      return {
        full_name: (name || '').trim().replace(/^"|"$/g, ''),
        email: (email || '').trim().replace(/^"|"$/g, '').toLowerCase()
      }
    }
    
    // Simple comma split fallback
    const parts = line.split(',')
    return {
      full_name: parts[0]?.trim() || '',
      email: parts[1]?.trim().toLowerCase() || ''
    }
  }).filter(s => s.email && s.full_name)
}

async function importStudent(student: StudentCSV): Promise<{ success: boolean; email: string; error?: string }> {
  try {
    // Create auth user with admin API (bypasses email confirmation)
    const { data: authData, error: authError } = await supabaseAdmin.auth.admin.createUser({
      email: student.email,
      password: DEFAULT_PASSWORD,
      email_confirm: true, // Mark email as confirmed (no verification needed)
      user_metadata: {
        full_name: student.full_name
      }
    })

    if (authError) {
      // If user already exists, that's okay
      if (authError.message.includes('already been registered')) {
        return { success: false, email: student.email, error: 'Already exists' }
      }
      throw authError
    }

    if (!authData.user) {
      throw new Error('No user data returned')
    }

    // Create profile entry
    const { error: profileError } = await supabaseAdmin
      .from('profiles')
      .upsert({
        id: authData.user.id,
        email: student.email,
        full_name: student.full_name,
        role: 'student',
        is_active: true,
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString()
      }, {
        onConflict: 'id'
      })

    if (profileError) {
      console.error(`Profile error for ${student.email}:`, profileError)
      // Don't fail completely - auth user was created
    }

    return { success: true, email: student.email }
  } catch (error: any) {
    return { success: false, email: student.email, error: error.message }
  }
}

async function main() {
  console.log('🎓 SVR Tuition - Student Import Script')
  console.log('=====================================\n')

  // Find CSV file
  const csvPath = path.join(__dirname, 'students.csv')
  
  if (!fs.existsSync(csvPath)) {
    console.error('❌ students.csv not found!')
    console.error(`Please place your CSV file at: ${csvPath}`)
    console.error('\nExpected CSV format:')
    console.error('full_name,email')
    console.error('John Doe,john@example.com')
    process.exit(1)
  }

  console.log('📂 Reading CSV file...')
  const students = await parseCSV(csvPath)
  console.log(`📊 Found ${students.length} students to import\n`)

  if (students.length === 0) {
    console.error('❌ No valid students found in CSV')
    process.exit(1)
  }

  // Preview first 3 students
  console.log('Preview of students to import:')
  students.slice(0, 3).forEach(s => console.log(`  - ${s.full_name} (${s.email})`))
  if (students.length > 3) console.log(`  ... and ${students.length - 3} more\n`)

  console.log('🚀 Starting import...\n')

  let successCount = 0
  let failCount = 0
  const errors: string[] = []

  for (let i = 0; i < students.length; i++) {
    const student = students[i]
    const result = await importStudent(student)
    
    if (result.success) {
      successCount++
      console.log(`✅ [${i + 1}/${students.length}] ${student.full_name} - ${student.email}`)
    } else {
      failCount++
      console.log(`❌ [${i + 1}/${students.length}] ${student.email}: ${result.error}`)
      errors.push(`${student.email}: ${result.error}`)
    }

    // Small delay to avoid rate limiting
    await new Promise(resolve => setTimeout(resolve, 100))
  }

  console.log('\n=====================================')
  console.log('📊 Import Summary')
  console.log('=====================================')
  console.log(`✅ Successful: ${successCount}`)
  console.log(`❌ Failed: ${failCount}`)
  console.log(`📝 Total: ${students.length}`)
  
  if (errors.length > 0) {
    console.log('\n❌ Errors:')
    errors.forEach(e => console.log(`  - ${e}`))
  }

  console.log('\n🔐 Default Password for all students:', DEFAULT_PASSWORD)
  console.log('⚠️  Students should change their password after first login!')
}

main().catch(console.error)
