import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import { basename, join } from "node:path";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

import { PagerClient } from "./client.js";
import { loadConfig } from "./config.js";

/** Read from the package rather than written twice, so it cannot drift. */
function version(): string {
  try {
    const here = fileURLToPath(new URL(".", import.meta.url));
    const pkg = readFileSync(join(here, "..", "package.json"), "utf8");
    return (JSON.parse(pkg).version as string) ?? "0.0.0";
  } catch {
    return "0.0.0";
  }
}

/** Label shown on the phone so the user knows which agent is asking. */
function agentLabel(): string {
  return process.env.NUDGE_AGENT ?? process.env.PAGER_AGENT ?? basename(process.cwd()) ?? "agent";
}

export async function runServer(): Promise<void> {
  const config = loadConfig();

  if (!config) {
    console.error(
      "[nudge] Not paired. Open the Nudge app on your phone and run:\n" +
        "          npx agent-nudge pair <CODE>\n",
    );
    process.exit(1);
  }

  const client = new PagerClient(config);
  const server = new McpServer({ name: "nudge", version: version() });

  server.registerTool(
    "ask_human",
    {
      title: "Ask the human (pages their phone)",
      description:
        "Page the user's phone with a question and BLOCK until they answer. " +
        "Use this the moment you hit a decision you cannot make alone — an " +
        "ambiguous requirement, a destructive or irreversible action, a " +
        "missing credential, or a fork where guessing wrong wastes " +
        "significant work. Prefer this over stopping and ending your turn: " +
        "the user is away from the keyboard and this reaches them. " +
        "Always supply 2-4 short, concrete options when the decision is a " +
        "choice — they become one-tap buttons on the lock screen. Keep the " +
        "question under about 20 words; put detail in `context`. Set `tag` " +
        "to the area of expertise so the right teammate is paged rather " +
        "than whoever happens to be nearest.",
      inputSchema: {
        question: z
          .string()
          .min(1)
          .describe("The decision, phrased in one short sentence."),
        options: z
          .array(z.string())
          .max(4)
          .optional()
          .describe(
            "2-4 short answers (a few words each). The first two become " +
              "tappable buttons on the notification itself.",
          ),
        context: z
          .string()
          .optional()
          .describe(
            "Optional extra detail shown under the question in the app: " +
              "what you tried, why it matters, what each option implies.",
          ),
        tag: z
          .string()
          .optional()
          .describe(
            "Area of expertise this decision belongs to, lowercase and one " +
              "word — e.g. security, infra, db, billing, legal, design. The " +
              "server routes to a teammate who owns that tag and is awake, " +
              "then escalates. Omit only when the question genuinely fits no " +
              "area; an omitted tag routes purely by who is available.",
          ),
        timeout_seconds: z
          .number()
          .int()
          .min(30)
          .max(3600)
          .optional()
          .describe("How long to wait before giving up. Defaults to 900 (15m)."),
      },
    },
    async ({ question, options, context, tag, timeout_seconds }) => {
      const result = await client.ask({
        question,
        options,
        context,
        tag,
        agent: agentLabel(),
        timeoutSeconds: timeout_seconds,
      });

      if (result.status === "answered") {
        return { content: [{ type: "text", text: result.answer }] };
      }

      return {
        isError: true,
        content: [
          {
            type: "text",
            text:
              result.status === "cancelled"
                ? "The user cancelled this question."
                : "No answer — the question timed out. Do not retry blindly; " +
                  "either proceed with the safest reversible option and say " +
                  "so, or stop and summarise what you need.",
          },
        ],
      };
    },
  );

  server.registerTool(
    "notify_human",
    {
      title: "Notify the human (no reply expected)",
      description:
        "Send a one-way notification to the user's phone. Use for 'finished', " +
        "'deployed', or 'this failed and I've stopped' — anything worth " +
        "interrupting them for that needs no answer. Returns immediately. " +
        "Do not use it for chatty progress updates.",
      inputSchema: {
        message: z.string().min(1).describe("One short sentence."),
        detail: z.string().optional().describe("Optional extra context."),
      },
    },
    async ({ message, detail }) => {
      const { delivered } = await client.send({
        question: message,
        context: detail,
        options: ["Got it"],
        agent: agentLabel(),
        timeoutSeconds: 3600,
      });

      return {
        content: [
          {
            type: "text",
            text:
              delivered > 0
                ? "Notification delivered."
                : "Queued in the app, but no phone is currently subscribed.",
          },
        ],
      };
    },
  );

  await server.connect(new StdioServerTransport());
  console.error(`[nudge] ready — paging ${config.server} as "${agentLabel()}"`);
}
