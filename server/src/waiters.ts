/**
 * In-memory rendezvous between the agent's long-poll and the phone's answer.
 *
 * This is only a latency optimisation: every waiter also polls the database on
 * an interval, so a missed signal (or a second server process) costs a short
 * delay rather than a lost answer.
 */

type Resolver = () => void;

const waiters = new Map<string, Set<Resolver>>();

/** Resolves when the question is signalled, or after `timeoutMs`. */
export function waitFor(questionId: string, timeoutMs: number): Promise<void> {
  return new Promise((resolve) => {
    let done = false;

    const finish = () => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      waiters.get(questionId)?.delete(finish);
      if (waiters.get(questionId)?.size === 0) waiters.delete(questionId);
      resolve();
    };

    const timer = setTimeout(finish, timeoutMs);

    let set = waiters.get(questionId);
    if (!set) {
      set = new Set();
      waiters.set(questionId, set);
    }
    set.add(finish);
  });
}

/** Wake everyone waiting on this question. */
export function signal(questionId: string): void {
  const set = waiters.get(questionId);
  if (!set) return;
  for (const resolve of [...set]) resolve();
}
