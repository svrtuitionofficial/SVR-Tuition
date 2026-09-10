import { test, expect } from '@playwright/test';

test.describe('Student Enrollment & Dashboard Flows', () => {
  test.skip(!!(!process.env.TEST_STUDENT_EMAIL), 'E2E test credentials not provided in environment');

  // Use a mocked or pre-authenticated state in a real test
  test.beforeEach(async ({ page }) => {
    // Navigate directly to student dashboard, assuming auth bypass or pre-seeded cookies
    await page.goto('/student');
  });

  test('displays enrolled courses on the dashboard', async ({ page }) => {
    // Verify dashboard components
    await expect(page.locator('h1').filter({ hasText: /Dashboard/i })).toBeVisible();
    
    // Check if course cards are present
    const courseCards = page.locator('[data-course-card]');
    // Assuming at least one course is seeded for the test user
    await expect(courseCards.first()).toBeVisible();
  });

  test('student can access test results', async ({ page }) => {
    await page.goto('/student/results');
    
    await expect(page.locator('h1').filter({ hasText: /Results/i })).toBeVisible();
    
    // Check for result table or list
    const resultsList = page.locator('[data-result-item], table tr');
    await expect(resultsList.first()).toBeVisible();
  });

  test('student can view attendance records', async ({ page }) => {
    await page.goto('/student/attendance');
    
    await expect(page.locator('h1').filter({ hasText: /Attendance/i })).toBeVisible();
    
    // Verify presence of a calendar or attendance list
    const attendanceRecord = page.locator('[data-attendance-record], .calendar-day');
    await expect(attendanceRecord.first()).toBeVisible();
  });

  test('student can access homework assignments', async ({ page }) => {
    await page.goto('/student/homework');
    
    await expect(page.locator('h1').filter({ hasText: /Homework/i })).toBeVisible();
    
    // Check for pending or completed homework items
    const homeworkItem = page.locator('[data-homework-item]');
    await expect(homeworkItem.first()).toBeVisible();
  });
});
