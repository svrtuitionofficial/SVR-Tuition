import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/admin/import_screen.dart';

List<ImportRow> _validate(String csv, {String pw = '', Set<String> existing = const {}, Map<String, ImportBatch> batches = const {}}) =>
    validateImport(parseStudentCsv(csv).records, batchesByName: batches, existingEmails: existing, defaultPassword: pw, today: '2026-10-03');

void main() {
  test('parseCsvLines handles BOM, CRLF, quotes, escaped quotes and newlines inside quotes', () {
    final r = parseCsvLines('﻿Name,Address\r\n"Sharma, Priya","12 ""MG"" Road\r\nBengaluru"\r\n\r\nRavi,x\n');
    expect(r.problems, isEmpty);
    expect(r.lines.map((l) => l.cells), [
      ['Name', 'Address'],
      ['Sharma, Priya', '12 "MG" Road\r\nBengaluru'],
      ['Ravi', 'x'],
    ]);
    expect(r.lines.map((l) => l.line), [1, 2, 5]);
  });

  test('parseCsvLines picks ; or tab from the header and flags an unclosed quote', () {
    expect(parseCsvLines('Name;Email\nA;a@b.co').lines.last.cells, ['A', 'a@b.co']);
    expect(parseCsvLines('Name\tEmail\nA\ta@b.co').lines.last.cells, ['A', 'a@b.co']);
    expect(parseCsvLines('Name,Email\n"A,a@b.co\nB,b@b.co').problems.single, contains('Line 2'));
  });

  test('header aliases map to API fields; unknown columns and extra cells are problems; no name/email is fatal', () {
    final p = parseStudentCsv('Student Name,E-mail,Mobile No.,Parent Phone,Batch Name,Notes\nA,a@b.co,98765 43210,9876543211,X,hi,extra');
    expect(p.fatal, isNull);
    expect(p.records.single.fields, {'full_name': 'A', 'email': 'a@b.co', 'phone': '98765 43210', 'father_phone': '9876543211', 'batch': 'X'});
    expect(p.problems.length, 2);
    expect(p.problems.first, contains('Notes'));
    expect(parseStudentCsv('Email\na@b.co').fatal, contains('name'));
    expect(parseStudentCsv('Name\nA').fatal, contains('email'));
    expect(parseStudentCsv('').fatal, isNotNull);
    expect(parseStudentCsv('Name,Email\n').fatal, contains('no student rows'));
  });

  test('dry run flags missing/invalid fields, duplicates, existing accounts and passwords', () {
    final rows = _validate(
      'Name,Email,Phone,Password,DOB,Address\n'
      'A,A@X.com,98765-43210,secret1,15/04/2012,12 MG Road Bengaluru\n'
      ',bad-email,123,,,\n'
      'C,a@x.com,,secret1,,\n'
      'D,taken@x.com,,secret1,2030-01-01,short\n'
      'E,e@x.com,,abc,2012-02-30,\n',
      existing: {'taken@x.com'},
    );
    expect(rows[0].ready, isTrue);
    expect(rows[0].f('email'), 'a@x.com');
    expect(rows[0].f('phone'), '9876543210');
    expect(rows[0].f('date_of_birth'), '2012-04-15');
    expect(rows[0].createBody('')['password'], 'secret1');
    expect(rows[1].errors, containsAll(['Name is missing', 'Invalid email', 'Invalid phone (10-15 digits)']));
    expect(rows[1].errors.any((e) => e.startsWith('No password')), isTrue);
    expect(rows[2].errors, ['Duplicate email (same as line 2)']);
    expect(rows[3].errors, containsAll(['Email already has an account', 'Date of birth is in the future', 'Address must be at least 10 characters']));
    expect(rows[4].errors, containsAll(['Password must be at least 6 characters', 'Date of birth must be YYYY-MM-DD or DD/MM/YYYY']));
  });

  test('default password fills blank cells only', () {
    final rows = _validate('Name,Email,Password\nA,a@x.com,\nB,b@x.com,own123\n', pw: 'school1');
    expect(rows.every((r) => r.ready), isTrue);
    expect(rows[0].createBody('school1')['password'], 'school1');
    expect(rows[1].createBody('school1')['password'], 'own123');
  });

  test('batches match case-insensitively, unknown batches error, seats run out in file order', () {
    const b = ImportBatch(id: 'b1', name: 'Class 8 Maths', seatsLeft: 1);
    final rows = _validate('Name,Email,Batch\nA,a@x.com,class 8  maths\nB,b@x.com,CLASS 8 MATHS\nC,c@x.com,Physics\nD,d@x.com,\n', pw: 'secret1', batches: {'class 8 maths': b});
    expect(rows[0].batch?.id, 'b1');
    expect(rows[0].ready, isTrue);
    expect(rows[1].errors, ['Batch "Class 8 Maths" is full']);
    expect(rows[2].errors, ['Unknown batch "Physics"']);
    expect(rows[3].ready && rows[3].batch == null, isTrue);
  });

  test('error report lists error rows and failed imports', () {
    final rows = _validate('Name,Email\n,a@x.com\nB,b@x.com\nC,c@x.com\n', pw: 'secret1');
    final csv = importErrorReportCsv(rows, {3: const ImportResult(ImportOutcome.failed, 'User already registered'), 4: const ImportResult(ImportOutcome.created)});
    final lines = csv.split('\n');
    expect(lines.first, 'Line,Name,Email,Batch,Problem');
    expect(lines.length, 3);
    expect(lines[1], startsWith('2,,a@x.com'));
    expect(lines[2], '3,B,b@x.com,,User already registered');
  });

  test('template parses cleanly', () {
    final p = parseStudentCsv(importTemplateCsv);
    expect(p.problems, isEmpty);
    expect(p.records.single.fields.keys.toSet(), importFields.toSet());
  });
}
