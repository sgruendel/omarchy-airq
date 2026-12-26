const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const os = require("node:os")
const path = require("node:path")
const { spawnSync } = require("node:child_process")

const root = path.join(__dirname, "..")
const runner = ["/usr/lib/qt6/bin/qmltestrunner", "/usr/lib/x86_64-linux-gnu/qt6/bin/qmltestrunner"]
  .find((file) => fs.existsSync(file))
// CI must run these; a checkout without Qt's test runner may skip them.
const skip = !runner && !process.env.CI ? "qmltestrunner (Qt 6) is not installed" : false

test("service handles requests, retries and changing settings", { skip }, (t) => {
  assert.ok(runner, "qmltestrunner (Qt 6) is not installed")
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), "omarchy-airq-qml-"))
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }))

  fs.cpSync(path.join(__dirname, "qml"), directory, { recursive: true })
  fs.mkdirSync(path.join(directory, "plugin"))
  for (const file of ["Service.qml", "Model.js"])
    fs.copyFileSync(path.join(root, file), path.join(directory, "plugin", file))
  const response = fs.readFileSync(path.join(__dirname, "fixtures", "device-response.json"), "utf8")
  fs.writeFileSync(path.join(directory, "fixture.js"),
    `var password = "password"\nvar response = ${JSON.stringify(response)}\n`)

  const result = spawnSync(runner,
    ["-import", path.join(directory, "imports"), "-input", path.join(directory, "tst_service.qml")],
    { encoding: "utf8", timeout: 60000,
      env: { ...process.env, QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software" } })
  assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`)
})
