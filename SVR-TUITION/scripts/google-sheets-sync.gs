// =====================================================
// SVR Tuition - Google Sheets Setup & Sync Script
// =====================================================
// HOW TO USE:
// 1. Open your Google Sheet
// 2. Click Extensions > Apps Script
// 3. Delete existing code and paste this entire script
// 4. Fill in SUPABASE_URL and SUPABASE_KEY below
// 5. Click Save, then Run > setupAllSheets
// 6. To sync live data: Run > syncAllFromSupabase
// =====================================================

// ── CONFIGURE YOUR SUPABASE CREDENTIALS HERE ──────
var SUPABASE_URL = "https://vgdlqzytxbgphqfkqfyl.supabase.co";
var SUPABASE_KEY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZnZGxxenl0eGJncGhxZmtxZnlsIiwicm9sZSI6ImFub24iLCJpYXQiOjE3Njk4NjU3NzksImV4cCI6MjA4NTQ0MTc3OX0.FCULGoDCmTflgJhMlsXg52BP1KshGtztiaxEfEcG4Hk";
// ──────────────────────────────────────────────────

// =====================================================
// MAIN SETUP - Run this first
// =====================================================
function setupAllSheets() {
  setupStudentsSheet();
  setupBatchesSheet();
  setupEnrollmentsSheet();
  setupAttendanceSheet();
  setupFeesSheet();
  setupMarksSheet();
  setupExamsSheet();
  setupHomeworkSheet();
  setupDashboardSheet();
  SpreadsheetApp.getActiveSpreadsheet().toast("All sheets set up successfully!", "SVR Tuition", 5);
}

// =====================================================
// SYNC ALL DATA FROM SUPABASE - Run after setup
// =====================================================
function syncAllFromSupabase() {
  if (SUPABASE_URL === "https://YOUR_PROJECT_ID.supabase.co") {
    SpreadsheetApp.getUi().alert("Please configure SUPABASE_URL and SUPABASE_KEY in the script first.");
    return;
  }
  syncStudents();
  syncBatches();
  syncEnrollments();
  syncAttendance();
  syncPayments();
  syncMarks();
  syncExams();
  updateDashboard();
  SpreadsheetApp.getActiveSpreadsheet().toast("All data synced from Supabase!", "SVR Tuition", 5);
}

// =====================================================
// HELPER: Fetch from Supabase REST API
// =====================================================
function supabaseFetch(table, params) {
  var url = SUPABASE_URL + "/rest/v1/" + table;
  if (params) url += "?" + params;
  var options = {
    method: "get",
    headers: {
      "apikey": SUPABASE_KEY,
      "Authorization": "Bearer " + SUPABASE_KEY,
      "Content-Type": "application/json"
    },
    muteHttpExceptions: true
  };
  var response = UrlFetchApp.fetch(url, options);
  if (response.getResponseCode() !== 200) {
    throw new Error("Supabase error " + response.getResponseCode() + ": " + response.getContentText());
  }
  return JSON.parse(response.getContentText());
}

// =====================================================
// HELPER: Get or create a sheet
// =====================================================
function getOrCreateSheet(name) {
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = ss.getSheetByName(name);
  if (!sheet) {
    sheet = ss.insertSheet(name);
  } else {
    sheet.clear();
  }
  return sheet;
}

// =====================================================
// HELPER: Style header row
// =====================================================
function styleHeader(sheet, numCols) {
  var header = sheet.getRange(1, 1, 1, numCols);
  header.setBackground("#1a73e8");
  header.setFontColor("#ffffff");
  header.setFontWeight("bold");
  header.setFontSize(11);
  sheet.setFrozenRows(1);
  sheet.setColumnWidths(1, numCols, 150);
}

// =====================================================
// SHEET 1: STUDENTS
// =====================================================
function setupStudentsSheet() {
  var sheet = getOrCreateSheet("Students");
  var headers = [
    "Student ID", "Full Name", "Email", "Phone",
    "Role", "Is Active", "Payment Locked", "Suspended",
    "Suspension Reason", "Created At"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);
  sheet.setName("Students");
}

function syncStudents() {
  var sheet = getOrCreateSheet("Students");
  var headers = [
    "Student ID", "Full Name", "Email", "Phone",
    "Role", "Is Active", "Payment Locked", "Suspended",
    "Suspension Reason", "Created At"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  var data = supabaseFetch("profiles", "role=eq.student&order=full_name.asc&select=id,full_name,email,phone,role,is_active,is_payment_locked,is_suspended,suspension_reason,created_at");
  if (data.length === 0) return;

  var rows = data.map(function(s) {
    return [
      s.id || "",
      s.full_name || "",
      s.email || "",
      s.phone || "",
      s.role || "",
      s.is_active ? "Yes" : "No",
      s.is_payment_locked ? "Yes" : "No",
      s.is_suspended ? "Yes" : "No",
      s.suspension_reason || "",
      s.created_at ? new Date(s.created_at).toLocaleString() : ""
    ];
  });
  sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);
  sheet.autoResizeColumns(1, headers.length);
}

// =====================================================
// SHEET 2: BATCHES
// =====================================================
function setupBatchesSheet() {
  var sheet = getOrCreateSheet("Batches");
  var headers = [
    "Batch ID", "Batch Name", "Subject", "Grade",
    "Schedule", "Fee Amount (₹)", "Capacity", "Is Active", "Created At"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  // Add sample data from seed.sql
  var sampleData = [
    ["", "Class 10 Mathematics", "Mathematics", "10", "Mon, Wed, Fri - 4:00 PM to 5:30 PM", "2,500", "30", "Yes", ""],
    ["", "Class 10 Science",     "Science",     "10", "Tue, Thu, Sat - 4:00 PM to 5:30 PM", "2,500", "30", "Yes", ""],
    ["", "Class 12 Physics",     "Physics",     "12", "Mon, Wed, Fri - 6:00 PM to 7:30 PM", "3,000", "30", "Yes", ""],
    ["", "Class 12 Chemistry",   "Chemistry",   "12", "Tue, Thu, Sat - 6:00 PM to 7:30 PM", "3,000", "30", "Yes", ""],
    ["", "Class 12 Mathematics", "Mathematics", "12", "Mon, Wed, Fri - 5:00 PM to 6:30 PM", "3,000", "30", "Yes", ""],
    ["", "Class 8 Foundation",   "All Subjects","8",  "Mon to Fri - 3:00 PM to 4:30 PM",    "2,000", "30", "Yes", ""]
  ];
  sheet.getRange(2, 1, sampleData.length, headers.length).setValues(sampleData);
  sheet.autoResizeColumns(1, headers.length);
}

function syncBatches() {
  var sheet = getOrCreateSheet("Batches");
  var headers = [
    "Batch ID", "Batch Name", "Subject", "Grade",
    "Schedule", "Fee Amount (₹)", "Capacity", "Is Active", "Created At"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  var data = supabaseFetch("batches", "order=name.asc&select=id,name,subject,grade,schedule,fee_amount,capacity,is_active,created_at");
  if (data.length === 0) return;

  var rows = data.map(function(b) {
    return [
      b.id || "",
      b.name || "",
      b.subject || "",
      b.grade || "",
      b.schedule || "",
      b.fee_amount ? (b.fee_amount / 100).toLocaleString("en-IN") : "",
      b.capacity || "",
      b.is_active ? "Yes" : "No",
      b.created_at ? new Date(b.created_at).toLocaleString() : ""
    ];
  });
  sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);
  sheet.autoResizeColumns(1, headers.length);
}

// =====================================================
// SHEET 3: ENROLLMENTS
// =====================================================
function setupEnrollmentsSheet() {
  var sheet = getOrCreateSheet("Enrollments");
  var headers = [
    "Enrollment ID", "Student Name", "Student Email",
    "Batch Name", "Subject", "Is Active", "Enrolled Date"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);
}

function syncEnrollments() {
  var sheet = getOrCreateSheet("Enrollments");
  var headers = [
    "Enrollment ID", "Student Name", "Student Email",
    "Batch Name", "Subject", "Is Active", "Enrolled Date"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  var data = supabaseFetch("enrollments", "select=id,is_active,enrolled_at,profiles!student_id(full_name,email),batches(name,subject)&order=enrolled_at.desc");
  if (data.length === 0) return;

  var rows = data.map(function(e) {
    return [
      e.id || "",
      e.profiles ? e.profiles.full_name || "" : "",
      e.profiles ? e.profiles.email || "" : "",
      e.batches ? e.batches.name || "" : "",
      e.batches ? e.batches.subject || "" : "",
      e.is_active ? "Yes" : "No",
      e.enrolled_at ? new Date(e.enrolled_at).toLocaleDateString() : ""
    ];
  });
  sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);
  sheet.autoResizeColumns(1, headers.length);
}

// =====================================================
// SHEET 4: ATTENDANCE
// =====================================================
function setupAttendanceSheet() {
  var sheet = getOrCreateSheet("Attendance");
  var headers = [
    "Date", "Student Name", "Student Email",
    "Batch Name", "Subject", "Status", "Notes", "Marked By"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  // Color code status column hint
  var hint = sheet.getRange("F1");
  hint.setNote("Values: present (green), absent (red), late (orange)");
}

function syncAttendance() {
  var sheet = getOrCreateSheet("Attendance");
  var headers = [
    "Date", "Student Name", "Student Email",
    "Batch Name", "Subject", "Status", "Notes", "Marked By"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  // Fetch last 90 days
  var fromDate = new Date();
  fromDate.setDate(fromDate.getDate() - 90);
  var fromStr = fromDate.toISOString().split("T")[0];

  var data = supabaseFetch("attendance",
    "date=gte." + fromStr +
    "&order=date.desc,profiles!student_id->full_name.asc" +
    "&select=date,status,notes,profiles!student_id(full_name,email),batches(name,subject),marked_by_profile:profiles!marked_by(full_name)"
  );
  if (data.length === 0) return;

  var rows = data.map(function(a) {
    return [
      a.date || "",
      a.profiles ? a.profiles.full_name || "" : "",
      a.profiles ? a.profiles.email || "" : "",
      a.batches ? a.batches.name || "" : "",
      a.batches ? a.batches.subject || "" : "",
      a.status || "",
      a.notes || "",
      a.marked_by_profile ? a.marked_by_profile.full_name || "" : ""
    ];
  });
  sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);

  // Color code status
  for (var i = 0; i < rows.length; i++) {
    var statusCell = sheet.getRange(i + 2, 6);
    if (rows[i][5] === "present") statusCell.setBackground("#d4edda");
    else if (rows[i][5] === "absent") statusCell.setBackground("#f8d7da");
    else if (rows[i][5] === "late") statusCell.setBackground("#fff3cd");
  }
  sheet.autoResizeColumns(1, headers.length);
}

// =====================================================
// SHEET 5: FEES & PAYMENTS
// =====================================================
function setupFeesSheet() {
  var sheet = getOrCreateSheet("Fees & Payments");
  var headers = [
    "Payment ID", "Student Name", "Student Email",
    "Amount (₹)", "Status", "Month", "Year",
    "Due Date", "Paid Date", "Description",
    "Is Overdue", "Payment Method", "Transaction ID"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  var hint = sheet.getRange("E1");
  hint.setNote("Values: pending, paid, failed, refunded");
}

function syncPayments() {
  var sheet = getOrCreateSheet("Fees & Payments");
  var headers = [
    "Payment ID", "Student Name", "Student Email",
    "Amount (₹)", "Status", "Month", "Year",
    "Due Date", "Paid Date", "Description",
    "Is Overdue", "Payment Method", "Transaction ID"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  var data = supabaseFetch("payments",
    "order=created_at.desc" +
    "&select=id,amount,status,month,year,due_date,paid_at,description,is_overdue,payment_method,transaction_id,profiles!student_id(full_name,email)"
  );
  if (data.length === 0) return;

  var monthNames = ["", "January", "February", "March", "April", "May", "June",
                    "July", "August", "September", "October", "November", "December"];

  var rows = data.map(function(p) {
    return [
      p.id || "",
      p.profiles ? p.profiles.full_name || "" : "",
      p.profiles ? p.profiles.email || "" : "",
      p.amount ? (p.amount / 100).toLocaleString("en-IN") : "",
      p.status || "",
      p.month ? monthNames[p.month] || p.month : "",
      p.year || "",
      p.due_date || "",
      p.paid_at ? new Date(p.paid_at).toLocaleDateString() : "",
      p.description || "",
      p.is_overdue ? "Yes" : "No",
      p.payment_method || "",
      p.transaction_id || ""
    ];
  });
  sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);

  // Color code payment status
  for (var i = 0; i < rows.length; i++) {
    var statusCell = sheet.getRange(i + 2, 5);
    var overdueCell = sheet.getRange(i + 2, 11);
    if (rows[i][4] === "paid") statusCell.setBackground("#d4edda");
    else if (rows[i][4] === "pending") statusCell.setBackground("#fff3cd");
    else if (rows[i][4] === "failed") statusCell.setBackground("#f8d7da");
    else if (rows[i][4] === "refunded") statusCell.setBackground("#d1ecf1");
    if (rows[i][10] === "Yes") overdueCell.setBackground("#f8d7da").setFontColor("#721c24");
  }
  sheet.autoResizeColumns(1, headers.length);
}

// =====================================================
// SHEET 6: MARKS
// =====================================================
function setupMarksSheet() {
  var sheet = getOrCreateSheet("Marks");
  var headers = [
    "Exam Name", "Batch", "Subject", "Exam Date",
    "Student Name", "Student Email",
    "Score", "Total Marks", "Percentage", "Remarks", "Graded By"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);
}

function syncMarks() {
  var sheet = getOrCreateSheet("Marks");
  var headers = [
    "Exam Name", "Batch", "Subject", "Exam Date",
    "Student Name", "Student Email",
    "Score", "Total Marks", "Percentage", "Remarks", "Graded By"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  var data = supabaseFetch("marks",
    "order=created_at.desc" +
    "&select=score,remarks,exams(title,exam_date,total_marks,batches(name,subject)),profiles!student_id(full_name,email),graded_by_profile:profiles!graded_by(full_name)"
  );
  if (data.length === 0) return;

  var rows = data.map(function(m) {
    var totalMarks = m.exams ? m.exams.total_marks || 100 : 100;
    var score = m.score || 0;
    var pct = totalMarks > 0 ? ((score / totalMarks) * 100).toFixed(1) + "%" : "";
    return [
      m.exams ? m.exams.title || "" : "",
      m.exams && m.exams.batches ? m.exams.batches.name || "" : "",
      m.exams && m.exams.batches ? m.exams.batches.subject || "" : "",
      m.exams ? m.exams.exam_date || "" : "",
      m.profiles ? m.profiles.full_name || "" : "",
      m.profiles ? m.profiles.email || "" : "",
      score,
      totalMarks,
      pct,
      m.remarks || "",
      m.graded_by_profile ? m.graded_by_profile.full_name || "" : ""
    ];
  });
  sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);

  // Color code percentage column
  for (var i = 0; i < rows.length; i++) {
    var pctCell = sheet.getRange(i + 2, 9);
    var pctVal = parseFloat(rows[i][8]);
    if (pctVal >= 75) pctCell.setBackground("#d4edda");
    else if (pctVal >= 50) pctCell.setBackground("#fff3cd");
    else if (pctVal > 0) pctCell.setBackground("#f8d7da");
  }
  sheet.autoResizeColumns(1, headers.length);
}

// =====================================================
// SHEET 7: EXAMS
// =====================================================
function setupExamsSheet() {
  var sheet = getOrCreateSheet("Exams");
  var headers = [
    "Exam ID", "Exam Name", "Batch", "Subject",
    "Category", "Exam Date", "Start Time", "End Time",
    "Total Marks", "Created At"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  // Sample upcoming exams
  var today = new Date();
  var in30 = new Date(today); in30.setDate(today.getDate() + 30);
  var in45 = new Date(today); in45.setDate(today.getDate() + 45);
  var sampleData = [
    ["", "Mid-Term Examination", "Class 10 Mathematics", "Mathematics", "tuition",
     in30.toLocaleDateString(), "04:00 PM", "06:00 PM", "100", ""],
    ["", "Quarterly Assessment", "Class 12 Physics", "Physics", "tuition",
     in45.toLocaleDateString(), "04:00 PM", "06:00 PM", "100", ""]
  ];
  sheet.getRange(2, 1, sampleData.length, headers.length).setValues(sampleData);
  sheet.autoResizeColumns(1, headers.length);
}

function syncExams() {
  var sheet = getOrCreateSheet("Exams");
  var headers = [
    "Exam ID", "Exam Name", "Batch", "Subject",
    "Category", "Exam Date", "Start Time", "End Time",
    "Total Marks", "Created At"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);

  var data = supabaseFetch("exams",
    "order=exam_date.desc" +
    "&select=id,name,category,exam_date,start_time,end_time,total_marks,created_at,batches(name,subject)"
  );
  if (data.length === 0) return;

  var rows = data.map(function(e) {
    return [
      e.id || "",
      e.name || "",
      e.batches ? e.batches.name || "" : "",
      e.batches ? e.batches.subject || "" : "",
      e.category || "",
      e.exam_date || "",
      e.start_time || "",
      e.end_time || "",
      e.total_marks || "",
      e.created_at ? new Date(e.created_at).toLocaleDateString() : ""
    ];
  });
  sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);
  sheet.autoResizeColumns(1, headers.length);
}

// =====================================================
// SHEET 8: HOMEWORK
// =====================================================
function setupHomeworkSheet() {
  var sheet = getOrCreateSheet("Homework");
  var headers = [
    "Homework ID", "Title", "Batch", "Subject",
    "Due Date", "Is Locked", "Created By", "Created At"
  ];
  sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
  styleHeader(sheet, headers.length);
}

// =====================================================
// SHEET 9: DASHBOARD (Summary)
// =====================================================
function setupDashboardSheet() {
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = ss.getSheetByName("Dashboard");
  if (!sheet) {
    sheet = ss.insertSheet("Dashboard", 0); // Insert as first sheet
  } else {
    sheet.clear();
  }

  sheet.setColumnWidth(1, 250);
  sheet.setColumnWidth(2, 180);
  sheet.setColumnWidth(3, 180);

  // Title
  sheet.getRange("A1:C1").merge().setValue("SVR TUITION - DASHBOARD")
    .setBackground("#1a73e8").setFontColor("#ffffff")
    .setFontWeight("bold").setFontSize(16)
    .setHorizontalAlignment("center");

  sheet.getRange("A2:C2").merge().setValue("Last Updated: " + new Date().toLocaleString())
    .setBackground("#e8f0fe").setFontSize(10)
    .setHorizontalAlignment("center");

  // Section headers
  var sections = [
    ["A4", "METRIC", "VALUE", "NOTES"],
    ["A6", "Total Students", '=COUNTA(Students!B2:B)', "Active in system"],
    ["A7", "Total Batches", '=COUNTA(Batches!B2:B)', "Configured batches"],
    ["A8", "Total Enrollments", '=COUNTA(Enrollments!A2:A)', "Student-batch pairs"],
    ["A10", "Fees Paid", '=COUNTIF(\'Fees & Payments\'!E2:E,"paid")', "Paid payments"],
    ["A11", "Fees Pending", '=COUNTIF(\'Fees & Payments\'!E2:E,"pending")', "Pending payments"],
    ["A12", "Fees Overdue", '=COUNTIF(\'Fees & Payments\'!K2:K,"Yes")', "Overdue payments"],
    ["A14", "Attendance: Present", '=COUNTIF(Attendance!F2:F,"present")', "Last 90 days"],
    ["A15", "Attendance: Absent", '=COUNTIF(Attendance!F2:F,"absent")', "Last 90 days"],
    ["A16", "Attendance: Late", '=COUNTIF(Attendance!F2:F,"late")', "Last 90 days"],
    ["A18", "Total Exams", '=COUNTA(Exams!A2:A)', "Exams created"],
    ["A19", "Marks Entered", '=COUNTA(Marks!A2:A)', "Mark records"],
  ];

  sections.forEach(function(row) {
    if (row[0] === "A4") {
      var headerRange = sheet.getRange(row[0] + ":C" + row[0].substring(1));
      headerRange.setValues([[row[1], row[2], row[3]]]);
      headerRange.setBackground("#34a853").setFontColor("#ffffff").setFontWeight("bold");
    } else {
      var rowNum = parseInt(row[0].substring(1));
      sheet.getRange(row[0]).setValue(row[1]);
      sheet.getRange("B" + rowNum).setFormula(row[2]);
      sheet.getRange("C" + rowNum).setValue(row[3]);
      sheet.getRange("B" + rowNum).setBackground("#f8f9fa").setHorizontalAlignment("center").setFontWeight("bold");
    }
  });

  // Alternate row colors for readability
  [6,8,10,12,14,16,18].forEach(function(r) {
    sheet.getRange("A" + r + ":C" + r).setBackground("#f1f8ff");
  });

  sheet.setName("Dashboard");
}

function updateDashboard() {
  setupDashboardSheet();
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName("Dashboard");
  sheet.getRange("A2:C2").merge().setValue("Last Updated: " + new Date().toLocaleString())
    .setBackground("#e8f0fe").setFontSize(10)
    .setHorizontalAlignment("center");
}

// =====================================================
// MENU: Add custom menu to Google Sheets
// =====================================================
function onOpen() {
  SpreadsheetApp.getUi()
    .createMenu("SVR Tuition")
    .addItem("Setup All Sheets (first time)", "setupAllSheets")
    .addSeparator()
    .addItem("Sync All Data from Supabase", "syncAllFromSupabase")
    .addItem("Sync Students Only", "syncStudents")
    .addItem("Sync Batches Only", "syncBatches")
    .addItem("Sync Fees & Payments Only", "syncPayments")
    .addItem("Sync Attendance Only", "syncAttendance")
    .addItem("Sync Marks Only", "syncMarks")
    .addSeparator()
    .addItem("Update Dashboard", "updateDashboard")
    .addToUi();
}
