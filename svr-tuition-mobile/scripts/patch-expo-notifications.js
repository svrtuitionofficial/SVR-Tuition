const fs = require('fs')
const path = require('path')

const target = path.join(__dirname, '..', 'node_modules', 'expo-notifications', 'build', 'warnOfExpoGoPushUsage.js')

if (fs.existsSync(target)) {
  let content = fs.readFileSync(target, 'utf8')
  if (content.includes("throw new Error(message)")) {
    content = content.replace("throw new Error(message);", "didWarn = true; console.warn(message);")
    fs.writeFileSync(target, content, 'utf8')
    console.log('[patch] Patched expo-notifications warnOfExpoGoPushUsage to prevent Expo Go crash.')
  }
}
