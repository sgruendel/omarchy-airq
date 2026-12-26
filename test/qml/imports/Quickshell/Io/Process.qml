import QtQuick

// Never runs anything: a test ends it with finish(). As with the real one,
// `running = false` only asks the process to stop, and `running` stays true
// until it has exited.
QtObject {
  id: root

  property var command: []
  property bool running: false
  property bool stdinEnabled: false
  property QtObject stdout: null
  property QtObject stderr: null
  property bool alive: false
  property bool stopRequested: false
  property string written: ""
  property var runs: []
  signal started()
  signal exited(int exitCode)

  function write(data) { written += data }

  function finish(exitCode, out, err) {
    if (stdout) stdout.text = out || ""
    if (stderr) stderr.text = err || ""
    alive = false
    running = false
    exited(exitCode)
  }

  onRunningChanged: {
    if (running && !alive) {
      alive = true
      stopRequested = false
      runs = runs.concat([command])
      started()
    } else if (!running && alive) {
      stopRequested = true
      running = true
    }
  }
}
