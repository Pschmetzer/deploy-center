// The settings pane of the deploy key: one text field, saved in the key's settings.
// Stream Deck calls this function once, with what the pane needs to talk to it.
window.connectElgatoStreamDeckSocket = (port, uuid, registerEvent, _info, actionInfo) => {
  const input = document.getElementById("project");
  input.value = JSON.parse(actionInfo).payload.settings.project || "";
  const socket = new WebSocket(`ws://127.0.0.1:${port}`);
  socket.onopen = () => socket.send(JSON.stringify({ event: registerEvent, uuid }));
  input.addEventListener("change", () => {
    socket.send(JSON.stringify({ event: "setSettings", context: uuid, payload: { project: input.value.trim() } }));
  });
};
