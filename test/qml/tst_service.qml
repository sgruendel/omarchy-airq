import QtQuick
import QtTest
import "fixture.js" as Fixture

Item {
  id: host

  property var service: null

  TestCase {
    name: "Service"

    function part(matches) {
      for (var i = 0; i < host.service.data.length; i++)
        if (matches(host.service.data[i])) return host.service.data[i]
      return null
    }

    function curl() { return part(function(o) { return o.command && o.command[0] === "curl" }) }
    function lookup() { return part(function(o) { return o.command && o.command[1] === "lookup" }) }
    function store() { return part(function(o) { return o.stdinEnabled === true }) }
    function waitFor(process) { tryVerify(function() { return !!process()?.running }) }
    function url() { var c = curl().command; return c[c.length - 1] }

    function configure(values) {
      host.service.configure(Object.assign({ host: "a.local", serial: "ONE", refreshSeconds: 3600 }, values))
    }

    function init() {
      var component = Qt.createComponent("plugin/Service.qml")
      compare(component.status, Component.Ready, component.errorString())
      host.service = component.createObject(host)
      part(function(o) { return o.interval === 2500 }).interval = 1
    }

    function cleanup() { host.service.destroy(); host.service = null; wait(0) }

    // Up to the first request being on its way.
    function start() {
      configure({})
      waitFor(lookup)
      lookup().finish(0, Fixture.password + "\n")
      waitFor(curl)
    }

    function test_readsTheDeviceWithTheStoredPassword() {
      start()
      compare(url(), "http://a.local/data/")
      curl().finish(0, Fixture.response)
      compare(host.service.readings.health, 994)
      compare(host.service.issue, null)
      verify(!host.service.fetching)
    }

    function test_identicalSettingsFromASecondMonitorAskNothingNew() {
      start()
      configure({})
      wait(20)
      compare(curl().runs.length, 1)
    }

    function test_asksForSettingsAndPassword() {
      configure({ host: "" })
      tryVerify(function() { return host.service.issue !== null })
      compare(host.service.issue.key, "notConfigured")
      configure({})
      waitFor(lookup)
      lookup().finish(1)
      compare(host.service.issue.key, "passwordNeeded")
      verify(host.service.credentialEntryVisible)
    }

    function test_changingHostDropsTheRunningRequest_data() {
      return [
        { tag: "host", change: { host: "b.local" }, url: "http://b.local/data/" },
        { tag: "serial", change: { serial: "TWO" }, url: "http://a.local/data/" }
      ]
    }
    function test_changingHostDropsTheRunningRequest(data) {
      start()
      configure(data.change)
      verify(curl().stopRequested)
      curl().finish(0, Fixture.response)
      compare(host.service.readings, null)
      compare(host.service.issue, null)
      if (data.tag === "serial") {
        waitFor(lookup)
        compare(lookup().command[lookup().command.length - 1], "TWO")
        lookup().finish(0, Fixture.password)
      }
      waitFor(curl)
      compare(url(), data.url)
      curl().finish(0, Fixture.response)
      compare(host.service.readings.health, 994)
    }

    function test_unreachableNewHostShowsNoOldReadings() {
      start()
      curl().finish(0, Fixture.response)
      configure({ host: "b.local" })
      compare(host.service.readings, null)
      waitFor(curl)
      curl().finish(7, "", "curl: (7) refused")
      compare(host.service.readings, null)
      compare(host.service.issue.detail, "curl: (7) refused")
    }

    function test_changingHostWhileAskingForThePasswordLooksItUpAgain() {
      configure({})
      waitFor(lookup)
      lookup().finish(1)
      verify(host.service.credentialEntryVisible)

      configure({ host: "b.local" })
      waitFor(lookup)
      verify(host.service.fetching)
      lookup().finish(1)
      compare(host.service.issue.key, "passwordNeeded")
      verify(host.service.credentialEntryVisible)
      verify(!host.service.fetching)
    }

    function test_wrongPasswordAsksAgainAfterRetries() {
      configure({})
      waitFor(lookup)
      lookup().finish(0, "wrong")
      for (var i = 0; i < 4; i++) {
        waitFor(curl)
        curl().finish(0, Fixture.response)
        compare(host.service.issue.key, i < 3 ? "unreadable" : "wrongPassword")
        compare(host.service.issue.retry, i < 3 ? i + 1 : 0)
      }
      verify(host.service.credentialEntryVisible)
    }

    function test_savesThePasswordOverStdinOnly() {
      configure({})
      waitFor(lookup)
      lookup().finish(1)
      verify(host.service.storeCredential("s3cret"))
      compare(store().written, "s3cret\n")
      compare(store().command.length, 2)
      verify(store().command[0].endsWith("/scripts/keyring-store.sh"))
      compare(store().command[1], "ONE")
      store().finish(1, "", "locked")
      compare(host.service.issue.key, "keyringSave")
      verify(host.service.credentialEntryVisible)
      verify(host.service.storeCredential("password"))
      store().finish(0)
      waitFor(curl)
      verify(!host.service.credentialEntryVisible)
    }
  }
}
