import type { PagerConfig } from "./config.js";

export interface AskInput {
  question: string;
  options?: string[];
  context?: string;
  agent?: string;
  tag?: string;
  timeoutSeconds?: number;
  /** Fired once the page is created, before the wait begins. */
  onSent?: (info: { id: string; delivered: number }) => void;
}

export type AskResult =
  | { status: "answered"; answer: string }
  | { status: "expired" | "cancelled" };

interface QuestionState {
  id: string;
  status: "pending" | "answered" | "expired" | "cancelled";
  answer: string | null;
}

export class PagerClient {
  constructor(private config: PagerConfig) {}

  private headers(): Record<string, string> {
    return {
      "content-type": "application/json",
      authorization: `Bearer ${this.config.token}`,
    };
  }

  private async request<T>(path: string, init: RequestInit = {}): Promise<T> {
    const res = await fetch(`${this.config.server}${path}`, {
      ...init,
      headers: { ...this.headers(), ...(init.headers ?? {}) },
    });

    if (res.status === 401) {
      throw new Error(
        "Nudge rejected the token. Re-pair with `npx agent-nudge pair <CODE>`.",
      );
    }
    if (!res.ok) {
      throw new Error(`Nudge server returned ${res.status} for ${path}`);
    }
    return res.json() as Promise<T>;
  }

  /** Create a page without waiting for the reply. */
  async send(
    input: AskInput,
  ): Promise<{ id: string; delivered: number; routedTo: string | null }> {
    return this.request("/api/questions", {
      method: "POST",
      body: JSON.stringify({
        question: input.question,
        options: input.options ?? [],
        context: input.context,
        tag: input.tag,
        agent: input.agent ?? "agent",
        timeoutSeconds: input.timeoutSeconds,
      }),
    });
  }

  /**
   * Page the phone and block until it's answered.
   *
   * The server holds each poll open for ~25s, so this is a long-poll loop
   * rather than a busy wait — a reply comes back within milliseconds of the
   * user tapping, and an idle wait costs a couple of requests a minute.
   */
  async ask(input: AskInput): Promise<AskResult> {
    const timeoutSeconds = input.timeoutSeconds ?? 900;
    const { id, delivered } = await this.send({ ...input, timeoutSeconds });
    input.onSent?.({ id, delivered });

    if (delivered === 0) {
      console.error(
        "[pager] no phone is subscribed — the question is only in the app inbox.",
      );
    }

    const deadline = Date.now() + timeoutSeconds * 1000;

    while (Date.now() < deadline) {
      const state = await this.request<QuestionState>(
        `/api/questions/${id}/wait`,
      ).catch((err) => {
        // Network blips shouldn't kill a 15-minute wait.
        console.error(`[pager] poll failed, retrying: ${(err as Error).message}`);
        return null;
      });

      if (!state) {
        await sleep(3000);
        continue;
      }

      if (state.status === "answered" && state.answer) {
        return { status: "answered", answer: state.answer };
      }
      if (state.status === "expired" || state.status === "cancelled") {
        return { status: state.status };
      }
    }

    await this.request(`/api/questions/${id}`, { method: "DELETE" }).catch(
      () => undefined,
    );
    return { status: "expired" };
  }
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
