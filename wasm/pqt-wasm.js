/* The glue for pqt's WebAssembly module.
 *
 * The module answers JSON in, JSON out: the request says which command to
 * run, the file's bytes travel beside it.
 *
 *   const pqt = await PQT.load("/parquet/assets/pqt.wasm");
 *   const info = pqt.call({ command: "info" }, bytes);
 */
(function (global) {
  "use strict";

  let wasm = null;

  /// Load the module.
  async function load(url) {
    const response = await fetch(url);
    if (!response.ok) {
      throw new Error("cannot load the module: " + response.status);
    }
    const bytes = await response.arrayBuffer();
    const { instance } = await WebAssembly.instantiate(bytes, {});
    wasm = instance.exports;
    return wasm;
  }

  /// Run one command on the bytes of a Parquet file.
  function call(request, data) {
    if (!wasm) {
      throw new Error("the module is not loaded yet");
    }
    const encoder = new TextEncoder();
    const decoder = new TextDecoder();

    const requestBytes = encoder.encode(JSON.stringify(request));
    const requestPtr = wasm.pqt_alloc(requestBytes.length);
    // The memory may grow when it is allocated, so the view is made after.
    new Uint8Array(wasm.memory.buffer, requestPtr, requestBytes.length).set(requestBytes);

    const dataPtr = wasm.pqt_alloc(data.length);
    new Uint8Array(wasm.memory.buffer, dataPtr, data.length).set(data);

    const answerPtr = wasm.pqt_run(
      requestPtr,
      requestBytes.length,
      dataPtr,
      data.length
    );
    const length = wasm.pqt_answer_length();
    const answer = new Uint8Array(wasm.memory.buffer, answerPtr, length);
    return JSON.parse(decoder.decode(answer));
  }

  global.PQT = { load, call };
})(typeof window !== "undefined" ? window : globalThis);
