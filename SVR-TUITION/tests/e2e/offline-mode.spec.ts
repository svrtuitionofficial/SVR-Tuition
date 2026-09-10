import { test, expect } from '@playwright/test';

test.describe('Offline Mode Simulation', () => {
  test.skip(!!(!process.env.TEST_TUTOR_EMAIL || !process.env.TEST_STUDENT_EMAIL), 'E2E test credentials not provided in environment');

  test.beforeEach(async ({ page }) => {
    // Navigate to a page that supports offline queuing, e.g., tutor attendance
    await page.goto('/tutor/attendance');
  });

  test('queues requests when network is offline and flushes when online', async ({ page, context }) => {
    // 1. Simulate offline mode
    await context.setOffline(true);
    
    // 2. Perform an action that triggers a network request (e.g., mark attendance)
    // Wait for the UI elements to be ready first
    const attendanceButton = page.locator('[data-attendance-status]').first();
    await expect(attendanceButton).toBeVisible();
    await attendanceButton.click();

    // 3. Verify that the UI reflects offline queuing
    const queueIndicator = page.locator('text=Queued for sync').first();
    await expect(queueIndicator).toBeVisible();

    // 4. Simulate network recovery
    await context.setOffline(false);
    
    // Trigger a flush manually if needed, or wait for auto-sync
    // e.g., await page.evaluate(() => window.dispatchEvent(new Event('online')));

    // 5. Verify that the queue flushes and UI updates to success
    const successIndicator = page.locator('text=Synced successfully').first();
    await expect(successIndicator).toBeVisible({ timeout: 10000 }); // Wait up to 10s for flush
  });

  test('allows viewing cached data while offline', async ({ page, context }) => {
    // Navigate to a page to populate the cache
    await page.goto('/student/results');
    await expect(page.locator('h1').filter({ hasText: /Results/i })).toBeVisible();
    
    // Go offline
    await context.setOffline(true);

    // Reload the page
    await page.reload();

    // Verify data is still visible from cache
    await expect(page.locator('h1').filter({ hasText: /Results/i })).toBeVisible();
    const resultsList = page.locator('[data-result-item], table tr');
    await expect(resultsList.first()).toBeVisible();
  });
});
