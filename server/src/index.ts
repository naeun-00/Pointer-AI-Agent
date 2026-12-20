import Anthropic from "@anthropic-ai/sdk";
import { createApp } from "./app.js";
import { loadConfig } from "./config.js";

const config = loadConfig();
// Credentials come from the environment (ANTHROPIC_API_KEY) and stay on the server.
const client = new Anthropic();
const app = createApp(config, client.beta.messages);

app.listen(config.port, () => {
  console.log(
    JSON.stringify({ evt: "listening", port: config.port, model: config.model, effort: config.effort }),
  );
});
