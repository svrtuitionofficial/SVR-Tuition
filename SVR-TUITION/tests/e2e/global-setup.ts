import { chromium, type FullConfig } from '@playwright/test';
import * as path from 'path';

/**
 * Global setup for Playwright tests
 * This script runs once before all tests. It can be used to authenticate
 * test users and save their storage states (cookies, local storage)
 * so that tests can reuse the authenticated session without logging in again.
 */
async function globalSetup(config: FullConfig) {
  const { baseURL } = config.projects[0].use;
  
  // Only attempt to create auth states if test credentials are provided
  // In a real CI environment, these would be set as secrets
  const studentEmail = process.env.TEST_STUDENT_EMAIL;
  const tutorEmail = process.env.TEST_TUTOR_EMAIL;
  const password = process.env.TEST_PASSWORD;

  if (!studentEmail || !tutorEmail || !password) {
    console.warn('⚠️  TEST_STUDENT_EMAIL, TEST_TUTOR_EMAIL, or TEST_PASSWORD is not set.');
    console.warn('⚠️  Skipping global authentication setup. Tests requiring auth will be skipped.');
    return;
  }

  const browser = await chromium.launch();
  
  try {
    // 1. Setup Student State
    const studentPage = await browser.newPage();
    await studentPage.goto(`${baseURL}/login`);
    await studentPage.fill('input[type="email"], input[name="email"]', studentEmail);
    await studentPage.fill('input[type="password"], input[name="password"]', password);
    await studentPage.click('button[type="submit"]');
    // Wait for successful navigation to dashboard
    await studentPage.waitForURL(/\/student/);
    // Save state
    await studentPage.context().storageState({ path: path.join(__dirname, '.auth/student.json') });
    await studentPage.close();

    // 2. Setup Tutor State
    const tutorPage = await browser.newPage();
    await tutorPage.goto(`${baseURL}/login`);
    await tutorPage.fill('input[type="email"], input[name="email"]', tutorEmail);
    await tutorPage.fill('input[type="password"], input[name="password"]', password);
    await tutorPage.click('button[type="submit"]');
    // Wait for successful navigation to dashboard
    await tutorPage.waitForURL(/\/tutor/);
    // Save state
    await tutorPage.context().storageState({ path: path.join(__dirname, '.auth/tutor.json') });
    await tutorPage.close();
    
    console.log('✅ Global authentication setup complete. Storage states saved.');
  } catch (error) {
    console.error('❌ Failed to complete global authentication setup:', error);
  } finally {
    await browser.close();
  }
}

export default globalSetup;
