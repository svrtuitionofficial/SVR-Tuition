import { test, expect } from '@playwright/test';

test.describe('Visual Regression Testing', () => {
  // We use test.describe.configure to allow visual tests to run consistently
  test.describe.configure({ mode: 'parallel' });

  test('login page visual regression', async ({ page }) => {
    await page.goto('/login', { waitUntil: 'networkidle' });
    
    // Wait for critical elements to render
    await expect(page.locator('input[type="email"], input[name="email"]')).toBeVisible();
    await expect(page.locator('button[type="submit"]')).toBeVisible();

    // Ensure animations are settled if there are any (e.g., Framer Motion)
    await page.waitForTimeout(3000); 

    // Take full page screenshot and compare with baseline
    await expect(page).toHaveScreenshot('login-page.png', {
      fullPage: true,
      maxDiffPixelRatio: 0.15, // More lenient for parallel load rendering differences
      threshold: 0.3, // Higher threshold for color/anti-aliasing
      timeout: 45000, // Explicitly set a longer timeout for this action
    });
  });

  test('student dashboard visual regression', async ({ page }) => {
    if (!process.env.TEST_STUDENT_EMAIL) test.skip();
    // Requires a seeded user session
    await page.goto('/student');
    await expect(page.locator('h1').filter({ hasText: /Dashboard/i })).toBeVisible();
    
    await page.waitForTimeout(1000);
    
    // Take full page screenshot and compare with baseline
    await expect(page).toHaveScreenshot('student-dashboard.png', {
      fullPage: true,
      maxDiffPixelRatio: 0.05,
    });
  });

  test('tutor dashboard visual regression', async ({ page }) => {
    if (!process.env.TEST_TUTOR_EMAIL) test.skip();
    // Requires a seeded user session
    await page.goto('/tutor');
    await expect(page.locator('h1').filter({ hasText: /Dashboard/i })).toBeVisible();
    
    await page.waitForTimeout(1000);
    
    await expect(page).toHaveScreenshot('tutor-dashboard.png', {
      fullPage: true,
      maxDiffPixelRatio: 0.05,
    });
  });
});
