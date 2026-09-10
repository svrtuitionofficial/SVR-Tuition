import { test, expect } from '@playwright/test';

test.describe('Tutor Marking Workflows', () => {
  test.skip(!process.env.TEST_TUTOR_EMAIL, 'E2E test credentials not provided in environment');
  
  // Use the pre-authenticated tutor state
  test.use({ storageState: 'tests/e2e/.auth/tutor.json' });

  test.beforeEach(async ({ page }) => {
    // Navigating to tutor dashboard is no longer needed in beforeEach
    // as each test goes to a specific page
  });

  test('tutor can access homework grading page', async ({ page }) => {
    await page.goto('/tutor/homework');
    
    // Verify homework section
    await expect(page.locator('h1').filter({ hasText: /Homework/i })).toBeVisible();
    
    // Should see a list of batches or assignments
    const batchSelect = page.locator('select, [role="combobox"]').first();
    await expect(batchSelect).toBeVisible();
  });

  test('tutor can assign marks for a test', async ({ page }) => {
    await page.goto('/tutor/results');
    
    // Select batch and test
    const batchSelect = page.locator('select[name="batch"], [aria-label="Select Batch"]');
    await expect(batchSelect).toBeVisible();
    
    // Verify that student list is rendered for marking
    const studentMarkInput = page.locator('input[type="number"], input[name*="mark"]').first();
    await expect(studentMarkInput).toBeVisible();
  });

  test('tutor can submit marks and see confirmation', async ({ page }) => {
    await page.goto('/tutor/results');
    
    // Fill in a mark
    const studentMarkInput = page.locator('input[type="number"], input[name*="mark"]').first();
    await studentMarkInput.fill('85');
    
    // Click submit/save
    const saveButton = page.locator('button').filter({ hasText: /Save|Submit/i }).first();
    await saveButton.click();
    
    // Verify toast or success message
    const successMessage = page.locator('text=saved successfully').first();
    await expect(successMessage).toBeVisible();
  });
});
