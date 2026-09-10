const fs = require('fs');
const path = require('path');

const dirs = [
  path.join(__dirname, 'src/app/api/files/view'),
  path.join(__dirname, 'src/app/api/files/download'),
  path.join(__dirname, 'src/app/api/files/log'),
  path.join(__dirname, 'src/app/api/push/subscribe'),
  path.join(__dirname, 'src/app/tutor/live-class'),
  path.join(__dirname, 'src/app/student/live-class'),
  path.join(__dirname, 'src/app/join'),
  path.join(__dirname, 'src/app/api/payments/record'),
  path.join(__dirname, 'src/app/api/payments/verify'),
  path.join(__dirname, 'src/app/student/payments'),
  path.join(__dirname, 'src/app/api/notifications/send'),
];

dirs.forEach(dir => {
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, '.gitkeep'), '');
  console.log(`✓ Created: ${dir}`);
});

console.log('\n✓ All directories created successfully!');
