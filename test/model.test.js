const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")

// Model.js starts with the QML directive `.pragma library`, which is not
// valid JavaScript. Strip it and evaluate the file with a `module` global so
// its own export guard fills module.exports.
function loadModel() {
  const file = path.join(__dirname, "..", "Model.js")
  const source = fs.readFileSync(file, "utf8").replace(/^\.pragma library[^\n]*\n/, "")
  const module = { exports: {} }
  new Function("module", "exports", source)(module, module.exports)
  return module.exports
}

const Model = loadModel()

// Captured from a physical air-Q /data/ endpoint using this disposable password.
const deviceResponse = fs.readFileSync(
  path.join(__dirname, "fixtures", "device-response.json"), "utf8")
const deviceResponsePassword = "password"

const i18nDir = path.join(__dirname, "..", "i18n")
const catalogs = Object.fromEntries(fs.readdirSync(i18nDir).map((file) =>
  [path.basename(file, ".json"), JSON.parse(fs.readFileSync(path.join(i18nDir, file), "utf8"))]))

// Stands in for Commons.Translations and I18n.formatNumber, in English.
const i18n = {
  t: (key) => catalogs.en[key] ?? key,
  tn: (key, count) => catalogs.en[key]?.[count === 1 ? "one" : "other"] ?? key,
  format: String
}
const commaFormat = (value) => String(value).replace(".", ",")

function samplePayload() {
  return {
    co2: [654.3, 12],
    temperature: [22.16, 0.1],
    humidity: [45.24, 0.5],
    radon: [42.4, 8],
    tvoc: [220.6, 15],
    health: 935,
    performance: 872,
    Status: "OK",
    timestamp: 1756600000000
  }
}

test("decrypts a response captured from a real device", () => {
  const parsed = Model.parseDataResponse(deviceResponse, deviceResponsePassword)

  assert.deepEqual(parsed, {
    tvoc: [8.9, 1.3],
    performance: 800,
    mold: [36.5, 20],
    humidity_abs: [12.617, 0.77],
    health: 994,
    measuretime: 1960,
    timestamp: 1788077138000,
    dHdt: 0,
    DeviceID: "c06df91b49d6dd86fb5013c1c7b7216f",
    Status: "OK",
    pressure_rel: [1016.44, 2.23],
    humidity: [72.082, 7.63],
    radon: [12.9, 9],
    pressure: [991.09, 1],
    temperature: [20.146, 1.05],
    uptime: 41,
    dewpt: [15.417, 0.96]
  })
})

test("rejects a wrong password, malformed envelopes, and oversized input", () => {
  assert.equal(Model.parseDataResponse(deviceResponse, "wrong-password"), null)
  assert.equal(Model.parseDataResponse(deviceResponse, ""), null)
  assert.equal(Model.parseDataResponse("not json", "device-password"), null)
  assert.equal(Model.parseDataResponse("{}", "device-password"), null)
  assert.equal(Model.parseDataResponse(JSON.stringify({ content: 42 }), "device-password"), null)
  assert.equal(Model.parseDataResponse(JSON.stringify({ content: "A".repeat(70000) }), "device-password"), null)
  assert.equal(Model.decryptContent("AAAA", "device-password"), "")
})

test("normalizes settings", () => {
  assert.equal(Model.integer("45", 30, 10, 3600), 45)
  assert.equal(Model.integer(undefined, 30, 10, 3600), 30)
  assert.equal(Model.integer("junk", 30, 10, 3600), 30)
  assert.equal(Model.integer(1, 30, 10, 3600), 10)
  assert.equal(Model.integer(99999, 30, 10, 3600), 3600)
  assert.equal(Model.deviceHost("http://airq.local/"), "airq.local")
  assert.equal(Model.deviceHost("192.0.2.7"), "192.0.2.7")
  assert.equal(Model.deviceHost(undefined), "")
})

test("reads scalar and [value, uncertainty] sensor readings", () => {
  const data = { co2: [654.3, 12], health: 935, broken: "n/a" }

  assert.equal(Model.number(data, "co2"), 654.3)
  assert.equal(Model.number(data, "health"), 935)
  assert.ok(Number.isNaN(Model.number(data, "missing")))
  assert.ok(Number.isNaN(Model.number(data, "broken")))
  assert.ok(Number.isNaN(Model.number(null, "co2")))
  assert.equal(Model.uncertainty(data, "co2"), 12)
  assert.ok(Number.isNaN(Model.uncertainty(data, "health")))
})

test("formats rounded readings, scores, and index percentages", () => {
  const data = { temperature: [22.16, 0.1], health: 935 }

  assert.equal(Model.rounded(22.16, 1, String), "22.2")
  assert.equal(Model.rounded(22.16, 1, commaFormat), "22,2")
  assert.equal(Model.rounded(80, 1, String), "80")
  assert.equal(Model.rounded(NaN, 1, String), "—")
  assert.equal(Model.reading(data, "temperature", 1, "°C", String), "22.2 °C")
  assert.equal(Model.reading(data, "missing", 1, "°C", String), "—")
  assert.equal(Model.score(data, "health", String), "93.5%")
  assert.equal(Model.indexPercent(data, "health"), 93.5)
})

test("classifies health index and radon states at their thresholds", () => {
  assert.equal(Model.indexState(80, 80, 60), "green")
  assert.equal(Model.indexState(79.9, 80, 60), "yellow")
  assert.equal(Model.indexState(59.9, 80, 60), "red")
  assert.equal(Model.indexState(NaN, 80, 60), "unavailable")

  assert.equal(Model.indexMarker("green"), "🟢")
  assert.equal(Model.indexMarker("yellow"), "🟡")
  assert.equal(Model.indexMarker("red"), "🔴")
  assert.equal(Model.indexMarker("unavailable"), "⚪")

  assert.equal(Model.radonState(50, 100), "good")
  assert.equal(Model.radonState(100, 100), "elevated")
  assert.equal(Model.radonState(300, 100), "high")
  assert.equal(Model.radonState(150, NaN), "elevated")
  assert.equal(Model.radonState(NaN, 100), "waiting")
})

test("builds metric rows only for sensors with readings", () => {
  const rows = Model.metricRows({ co2: [654.3, 12], temperature: [22.16, 0.1], broken: "n/a" }, i18n)

  assert.deepEqual(rows, [
    { key: "temperature", label: "Temperature", text: "22.2 °C" },
    { key: "co2", label: "CO₂", text: "654 ppm" }
  ])
})

test("normalizes the device Status field into lines", () => {
  assert.deepEqual(Model.statusLines({}), [])
  assert.deepEqual(Model.statusLines({ Status: "OK" }), [])
  assert.deepEqual(Model.statusLines({ Status: "co2 sensor warming up" }), ["co2 sensor warming up"])
  assert.deepEqual(Model.statusLines({ Status: { co2: "co2 sensor error", radon: "radon sensor error" } }),
    ["co2 sensor error", "radon sensor error"])
})

test("bounds the number and length of device Status lines", () => {
  const many = Object.fromEntries(Array.from({ length: 50 }, (_, i) => ["s" + i, "warming up"]))
  assert.equal(Model.statusLines({ Status: many }).length, 12)

  const [long] = Model.statusLines({ Status: "x".repeat(5000) })
  assert.equal(long.length, 200)
  assert.ok(long.endsWith("…"))

  assert.deepEqual(Model.statusLines({ Status: { a: { nested: true }, b: "", c: "line\none\u001b[0m" } }),
    ["line one [0m"])
  // Qt breaks lines at these two as well.
  assert.deepEqual(Model.statusLines({ Status: "a\u2028b\u2029c" }), ["a b c"])
})

test("leaves markup in device text for plain-text sinks to show literally", () => {
  const markup = '<img src="https://example.invalid/tracker">'
  assert.deepEqual(Model.statusLines({ Status: { co2: markup } }), [markup])
})

test("renders every Text element as plain text", () => {
  for (const name of fs.readdirSync(path.join(__dirname, "..")).filter((f) => f.endsWith(".qml"))) {
    const lines = fs.readFileSync(path.join(__dirname, "..", name), "utf8").split("\n")
    lines.forEach((line, index) => {
      const opening = line.match(/^(\s*)(?:\w+: )?Text \{$/)
      if (!opening) return
      const end = lines.findIndex((other, i) => i > index && other === opening[1] + "}")
      const body = lines.slice(index, end).join("\n")
      assert.match(body, /textFormat: Text\.PlainText/, `${name}:${index + 1} lacks Text.PlainText`)
    })
  }
})

test("describes measurement age in seconds, minutes, or hours", () => {
  const now = 1756600000000
  const measured = (ms, stale) => Model.measuredText({ timestamp: now - ms }, now, stale, i18n)

  assert.deepEqual(Model.measurementAge(now - 45 * 1000, now), { unit: "seconds", count: 45 })
  assert.equal(measured(45 * 1000, false), "Measured 45s ago")
  assert.equal(measured(5 * 60 * 1000, false), "Measured 5min ago")
  assert.equal(measured(3 * 60 * 60 * 1000, true), "Measured 3h ago · stale")
  assert.equal(Model.measurementAge(undefined, now), null)
  assert.equal(Model.measurementAge(now - 1000, NaN), null)
  assert.equal(Model.measuredText(null, now, false, i18n), "Measurement time unknown")
})

test("composes issue text from a key, detail, and retry count", () => {
  assert.equal(Model.issueText(null, 3, i18n), "")
  assert.equal(Model.issueText({ key: "keyring" }, 3, i18n), "Could not access GNOME Keyring")
  assert.equal(Model.issueText({ key: "requestFailed", detail: "curl: %2 <b>", retry: 2 }, 3, i18n),
    "air-Q request failed: curl: %2 <b> · retry 2/3")
})

test("ships complete catalogs with matching placeholders", () => {
  const holes = (text) => (text.match(/%[1-9]/g) ?? []).sort().join()
  for (const [code, catalog] of Object.entries(catalogs)) {
    assert.deepEqual(Object.keys(catalog).sort(), Object.keys(catalogs.en).sort(), code)
    for (const [key, entry] of Object.entries(catalog)) {
      const english = catalogs.en[key]
      const forms = typeof entry === "string" ? [entry] : Object.values(entry)
      if (typeof entry !== "string") assert.ok(entry.other, `${code} ${key} lacks "other"`)
      for (const form of forms)
        assert.equal(holes(form), holes(english.other ?? english), `${code} ${key}`)
    }
  }
})

test("the catalog holds exactly the keys the plugin uses", () => {
  const source = ["Model.js", ...fs.readdirSync(path.join(__dirname, "..")).filter((f) => f.endsWith(".qml"))]
    .map((name) => fs.readFileSync(path.join(__dirname, "..", name), "utf8")).join("\n")
  const found = (pattern) => Array.from(source.matchAll(pattern), (match) => match.slice(1)).flat()

  const used = new Set([
    // Written out in full.
    ...found(/"((?:index|panel|metric|radon|measured|status|line|error|credential|action)\.\w+)"/g),
    // Put together from a prefix and a value.
    ...Model.METRICS.map((metric) => "metric." + metric.key),
    ...[NaN, 1, 100, 300].map((value) => "radon." + Model.radonState(value, 100)),
    ...[1, 600, 36000].map((seconds) => "measured." + Model.measurementAge(1000, 1000 + seconds * 1000).unit),
    ...found(/indexLine\("(\w+)"/g).map((key) => "index." + key),
    ...found(/(?:failNow|scheduleRetry)\("(\w+)"/g).map((key) => "error." + key),
    ...found(/issue = \{ key: "(\w+)"/g).map((key) => "error." + key),
    ...found(/var key = [^?]*\? "(\w+)" : "(\w+)"/g).map((key) => "error." + key)
  ])

  // Equality, so a key this test can't find in the code fails as unused
  // instead of going unchecked.
  assert.deepEqual([...used].sort(), Object.keys(catalogs.en).sort())
})

test("composes tooltip lines and marks stale readings", () => {
  const data = samplePayload()
  const now = data.timestamp + 30 * 1000

  const fresh = Model.tooltipText(data, now, false, i18n)
  assert.ok(fresh.startsWith("Radon: 42 Bq/m³\n"))
  assert.ok(fresh.includes("\nCO₂: 654 ppm\n"))
  assert.ok(fresh.endsWith("Measured 30s ago"))

  const stale = Model.tooltipText(data, now, true, i18n)
  assert.ok(stale.endsWith("Measured 30s ago · stale"))

  assert.equal(Model.tooltipText(null, now, false, i18n), "")
})
