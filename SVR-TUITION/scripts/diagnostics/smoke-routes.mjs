import { spawn } from "node:child_process";
import net from "node:net";

const routes = [
  "/", "/join", "/contact", "/terms", "/privacy", "/login", "/signup", "/offline", "/admin", "/admin/students", "/admin/tutors", "/admin/batches", "/admin/exams", "/admin/payments", "/admin/analytics", "/admin/sheets", "/admin/linking", "/tutor", "/tutor/batches", "/tutor/marks", "/tutor/attendance", "/tutor/quiz-builder", "/tutor/live-class", "/tutor/homework", "/tutor/test-papers", "/tutor/test-papers/upload", "/tutor/calendar", "/tutor/chat", "/parent", "/parent/results", "/parent/calendar", "/parent/attendance", "/parent/payments", "/student", "/student/test-papers", "/student/results", "/student/payments", "/student/exams", "/student/chat", "/student/live-class", "/student/homework", "/student/calendar", "/student/attendance", "/admin/batches/INVALID/enrollments", "/student/homework/INVALID/view", "/tutor/homework/INVALID/submissions", "/tutor/test-papers/INVALID/submissions"
];

const baseUrl = "http://localhost:3010";
const startupTimeoutMs = 60000;

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function isPortOpen(port, host = "127.0.0.1") {
  return new Promise((resolve) => {
    const socket = new net.Socket();

    socket.setTimeout(500);
    socket.once("connect", () => {
      socket.destroy();
      resolve(true);
    });
    socket.once("timeout", () => {
      socket.destroy();
      resolve(false);
    });
    socket.once("error", () => {
      socket.destroy();
      resolve(false);
    });

    socket.connect(port, host);
  });
}

async function waitForServer() {
  const start = Date.now();
  while (Date.now() - start < startupTimeoutMs) {
    try {
      const res = await fetch(`${baseUrl}/login`, { redirect: "manual" });
      if (res.status > 0) return true;
    } catch {
      // ignore until timeout
    }
    await sleep(1000);
  }
  return false;
}

async function run() {
  let child = null;
  const portAlreadyInUse = await isPortOpen(3010);

  if (!portAlreadyInUse) {
    const npmCommand = process.platform === "win32" ? "npm.cmd" : "npm";

    child = spawn(npmCommand, ["run", "start", "--", "-p", "3010"], {
      stdio: ["ignore", "pipe", "pipe"],
      windowsHide: true,
      shell: false,
    });

    child.stdout.on("data", (d) => process.stderr.write(`[server] ${d}`));
    child.stderr.on("data", (d) => process.stderr.write(`[server] ${d}`));
  } else {
    process.stderr.write("[server] Port 3010 is already active; using existing server instance.\n");
  }

  const stopServer = async () => {
    if (!child || child.killed) {
      return;
    }

    if (!child.killed) {
      child.kill("SIGTERM");
      await sleep(1000);
      if (!child.killed) child.kill("SIGKILL");
    }
  };

  try {
    const ready = await waitForServer();
    if (!ready) {
      throw new Error("Server readiness check timed out after 60s");
    }

    const results = [];
    for (const route of routes) {
      try {
        const res = await fetch(`${baseUrl}${route}`, { redirect: "manual" });
        const location = res.headers.get("location");
        const record = { route, status: res.status, location: location ?? null };
        results.push(record);
        console.log(JSON.stringify(record));
      } catch (error) {
        const record = { route, status: null, location: null, error: String(error?.message ?? error) };
        results.push(record);
        console.log(JSON.stringify(record));
      }
    }

    const problematic = results.filter((r) => r.status === null || r.status >= 500);
    const summary = {
      totalRoutesChecked: results.length,
      serverErrors: results.filter((r) => typeof r.status === "number" && r.status >= 500).length,
      problematicRoutes: problematic.map((r) => ({ route: r.route, status: r.status, error: r.error ?? null })),
      redirectPatterns: (() => {
        const toLogin = results.filter((r) => r.location && /\/login(?:$|\?)/.test(r.location));
        return {
          protectedToLoginCount: toLogin.length,
          sampleProtectedToLogin: toLogin.slice(0, 10).map((r) => ({ route: r.route, location: r.location, status: r.status })),
        };
      })(),
    };

    console.log("SMOKE_SUMMARY " + JSON.stringify(summary));

    if (problematic.length > 0) {
      process.exitCode = 1;
    }
  } finally {
    await stopServer();
  }
}

run().catch(async (err) => {
  console.error("SMOKE_FATAL " + (err?.stack || err?.message || String(err)));
  process.exitCode = 1;
});
