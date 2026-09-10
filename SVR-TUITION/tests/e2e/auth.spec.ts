import { test, expect } from '@playwright/test';

test.describe('Authentication Flows', () => {
  test.skip(!!(!process.env.TEST_STUDENT_EMAIL || !process.env.TEST_TUTOR_EMAIL), 'E2E test credentials not provided in environment');

  test.beforeEach(async ({ page }) => {
    // Go to the login page before each test
    await page.goto('/login');
  });

  test('should display login form', async ({ page }) => {
    await expect(page).toHaveTitle(/svr|tuition|login/i);
    await expect(page.locator('input[type="email"], input[name="email"]')).toBeVisible();
    await expect(page.locator('input[type="password"], input[name="password"]')).toBeVisible();
    await expect(page.locator('button[type="submit"]')).toBeVisible();
  });

  // Skip these tests until a dedicated test environment with seeded data is available
  test('student can log in successfully', async ({ page }) => {
    await page.fill('input[type="email"]', 'teststudent@example.com');
    await page.fill('input[type="password"]', 'testpassword');
    await page.click('button[type="submit"]');

    // Verify redirection to student dashboard
    await expect(page).toHaveURL(/\/student/);
    await expect(page.locator('text=Student Dashboard').first()).toBeVisible();
  });

  test('tutor can log in successfully', async ({ page }) => {
    await page.fill('input[type="email"]', 'testtutor@example.com');
    await page.fill('input[type="password"]', 'testpassword');
    await page.click('button[type="submit"]');

    // Verify redirection to tutor dashboard
    await expect(page).toHaveURL(/\/tutor/);
    await expect(page.locator('text=Tutor Dashboard').first()).toBeVisible();
  });

  test('shows error on invalid credentials', async ({ page }) => {
    await page.fill('input[type="email"]', 'invalid@example.com');
    await page.fill('input[type="password"]', 'wrongpassword');
    await page.click('button[type="submit"]');

    // Wait for the error message/toast
    const errorMessage = page.locator('text=Invalid login credentials').first();
    await expect(errorMessage).toBeVisible();
  });
});
