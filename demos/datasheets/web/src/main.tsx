import React from "react";
import { createRoot } from "react-dom/client";
import { App } from "./App";
import {initCore, generateCSS} from "../../../../platform/converged/core/src/wasm";

async function start() {
  await initCore();
  const style = document.createElement("style");
  style.textContent = generateCSS("rounded");
  document.head.append(style);
  createRoot(document.getElementById("root")!).render(<App />);
}
start().catch(error => { document.getElementById("root")!.textContent = `Cannot start Converged: ${error.message}`; });
