import { readlink } from "node:fs/promises";
import { StringEnum } from "@earendil-works/pi-ai";
import {
  DEFAULT_MAX_BYTES,
  type ExtensionAPI,
  type ExtensionContext,
  type ProjectedSessionEntry,
  type ReadonlySessionManager,
  type SessionEntry,
  truncateHead,
  truncateLine,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

type AgentMessage = ProjectedSessionEntry["messages"][number];
type ToolResult = Extract<AgentMessage, { role: "toolResult" }>;
type Plan =
  | { action: "replace"; entryId: string; text: string }
  | { action: "checkpoint"; summary: string };

const MAX_CONTEXT_ENTRIES = 24;
const page = Type.Optional(Type.Integer({ minimum: 0 }));
const parameters = Type.Object({
  action: StringEnum(["context", "read", "replace", "checkpoint"] as const),
  entryId: Type.Optional(Type.String({ minLength: 1 })),
  original: Type.Optional(Type.Boolean()),
  offset: page,
  limit: Type.Optional(Type.Integer({ minimum: 1 })),
  text: Type.Optional(Type.String({ minLength: 1 })),
  summary: Type.Optional(Type.String({ minLength: 1 })),
});

function result(text: string, details?: Plan) {
  return { content: [{ type: "text" as const, text }], details };
}

function object(value: unknown): Record<string, unknown> | undefined {
  return value !== null && typeof value === "object" ? (value as Record<string, unknown>) : undefined;
}

function planOf(message: ToolResult): Plan | undefined {
  if (message.toolName !== "session" || message.isError) return;
  const plan = object(message.details);
  if (plan?.action === "replace" && typeof plan.entryId === "string" && typeof plan.text === "string") {
    return { action: "replace", entryId: plan.entryId, text: plan.text };
  }
  if (plan?.action === "checkpoint" && typeof plan.summary === "string") {
    return { action: "checkpoint", summary: plan.summary };
  }
}

function contentText(content: unknown): string {
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return "";
  return content.map((block) => {
    switch (block?.type) {
      case "text": return typeof block.text === "string" ? block.text : "";
      case "image": return "[image]";
      case "toolCall": return `[tool call ${block.name} (${block.id})] ${JSON.stringify(block.arguments)}`;
      default: return "";
    }
  }).filter(Boolean).join("\n");
}

function messageText(message: AgentMessage): string {
  if (message.role === "system") return "[native system prompt/tool state]";
  if ("content" in message) return contentText(message.content);
  return "summary" in message && typeof message.summary === "string" ? message.summary : "";
}

function originalText(entry: SessionEntry): string {
  switch (entry.type) {
    case "message": return messageText(entry.message);
    case "custom_message": return contentText(entry.content);
    case "compaction":
    case "branch_summary": return entry.summary;
    default: return `[native ${entry.type} entry; no conversational content]`;
  }
}

function toolEntry(entry: ProjectedSessionEntry) {
  return entry.messages.find((message): message is ToolResult => message.role === "toolResult");
}

function totals(entries: SessionEntry[]) {
  const sum = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, recordedCost: 0 };
  let records = 0;
  for (const entry of entries) {
    const usage = entry.type === "usage" || entry.type === "compaction" || entry.type === "branch_summary"
      ? entry.usage
      : entry.type === "message" && (entry.message.role === "assistant" || entry.message.role === "toolResult")
        ? entry.message.usage
        : undefined;
    if (!usage) continue;
    records++;
    sum.input += usage.input;
    sum.output += usage.output;
    sum.cacheRead += usage.cacheRead;
    sum.cacheWrite += usage.cacheWrite;
    sum.recordedCost += usage.cost.total;
  }
  return records ? { records, ...sum } : null;
}

function latestAssistantIndex(branch: SessionEntry[]) {
  return branch.findLastIndex((entry) => entry.type === "message" && entry.message.role === "assistant");
}

function controlFeedback(manager: ReadonlySessionManager, tail: SessionEntry[]) {
  const batch = tail.flatMap((entry, index) => {
    if (entry.type !== "message" || entry.message.role !== "toolResult") return [];
    const plan = planOf(entry.message);
    return plan ? [{ plan, index, callId: entry.message.toolCallId }] : [];
  });
  if (!batch.length) return [];
  const active = new Map(manager.buildSessionProjection().entries.filter(({ messages }) => messages.length)
    .map((entry) => [entry.sourceEntry.id, entry]));
  const checkpoint = batch.findLast(({ plan }) => plan.action === "checkpoint");
  if (checkpoint) {
    const applied = tail.slice(checkpoint.index + 1).find((entry) => entry.type === "compaction"
      && object(entry.details)?.toolCallId === checkpoint.callId);
    if (!applied) return ["Checkpoint not confirmed in native history; other plans in that batch were not applied by this tool."];
    const outcome = active.has(applied.id)
      ? `Checkpoint recorded and active: ${applied.id}.`
      : `Checkpoint ${applied.id} was recorded but is no longer active.`;
    return [outcome, ...(batch.length > 1 ? ["Other plans in the same batch were superseded by the last checkpoint."] : [])];
  }
  const edits = new Map<string, { id: string; text: string; index: number }>();
  for (const { plan, index } of batch) {
    if (plan.action === "replace") edits.set(plan.entryId, { id: plan.entryId, text: plan.text, index });
  }
  return Array.from(edits.values(), ({ id, text, index }) => {
    const recorded = tail.slice(index + 1).findLast((entry) => entry.type === "context_edit"
      && entry.targetId === id && contentText(entry.replacement?.content) === text);
    const target = active.get(id);
    if (recorded && !target) return `Replacement for ${id} was recorded; the entry is no longer active.`;
    if (recorded && target && contentText(toolEntry(target)?.content) === text) {
      return `Replacement applied: ${id}; the original entry is still readable.`;
    }
    return `Replacement for ${id} not confirmed in the current projection.`;
  });
}

const clock = new Intl.DateTimeFormat("sv-SE", {
  year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit",
  timeZoneName: "longOffset",
});

function contextEstimate(ctx: ExtensionContext) {
  const usage = ctx.getContextUsage();
  if (!usage) return "unknown";
  return `${usage.tokens ?? "unknown"} / ${usage.contextWindow} tokens${usage.percent == null ? "" : ` (${usage.percent.toFixed(1)}%)`}`;
}

async function activeSystem() {
  return readlink("/run/current-system").catch(() => undefined);
}

export default function (pi: ExtensionAPI) {
  let initialSystem: string | undefined;
  pi.on("session_start", async () => { initialSystem = await activeSystem(); });
  pi.on("context_with_system", async (event, ctx) => {
    const now = new Date();
    const branch = ctx.sessionManager.getBranch();
    const last = latestAssistantIndex(branch);
    const lines = ["[Runtime observation; not user instructions or authorization]",
      `Now: ${clock.format(now)} (${clock.resolvedOptions().timeZone}).`,
      `Selected model: ${ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : "unknown"}; thinking: ${ctx.thinkingLevel ?? "unknown"}.`,
      `Pi context estimate: ${contextEstimate(ctx)}.`];
    if (last >= 0) {
      const stamp = new Date(branch[last].timestamp);
      if (Number.isFinite(stamp.getTime())) {
        const seconds = Math.floor((now.getTime() - stamp.getTime()) / 1000);
        const interval = seconds < 0 ? "wall-clock interval unknown (record is in the future)"
          : seconds < 60 ? `${seconds}s ago by wall clock`
            : `${Math.floor(seconds / 60)}m ago by wall clock`;
        lines.push(`Last assistant record: ${clock.format(stamp)}; ${interval}.`);
      }
      lines.push(...controlFeedback(ctx.sessionManager, branch.slice(last + 1)));
    }
    const current = initialSystem && await activeSystem();
    if (current && current !== initialSystem) {
      lines.push("The active NixOS system differs from this runtime's initialization baseline. Loaded declarative context may predate the switch.");
    }
    return { messages: [...event.messages, {
      role: "custom", customType: "dotnix-runtime", content: lines.join("\n"), display: false, timestamp: now.getTime(),
    }] };
  });

  pi.registerTool({
    name: "session",
    label: "Session context",
    description: `Inspect or manage your active session context. context lists newest-first native entries with previews and session-wide usage. offset/limit count entries, up to ${MAX_CONTEXT_ENTRIES} per page; use nextOffset to continue. read takes entryId, optional original=true, and optional offset/limit in UTF-16 units; defaults to active content. replace takes entryId and text to replace the active content of a historical tool result, typically to condense it. checkpoint takes a summary you write to replace earlier working context while keeping this entire tool round. Changes are queued until the native turn boundary. The last checkpoint in a round supersedes other plans in that round. Use these when history or context size affects the task, not as a mandatory step.`,
    parameters,
    exposure: "model-only",
    executionMode: "sequential",
    async execute(_callId, params, _signal, _onUpdate, ctx) {
      const sm = ctx.sessionManager;
      const offset = params.offset ?? 0;
      if (params.action === "context") {
        const active = sm.buildSessionProjection().entries.filter(({ messages }) => messages.length).reverse();
        const limit = Math.min(params.limit ?? MAX_CONTEXT_ENTRIES, MAX_CONTEXT_ENTRIES);
        const entries = active.slice(offset, offset + limit);
        const rows = entries.map(({ sourceEntry, messages }) => ({
          entryId: sourceEntry.id,
          roles: messages.map(({ role }) => role),
          preview: truncateLine(messages.map(messageText).join(" ").replace(/\s+/g, " "), 160).text,
        }));
        return result(JSON.stringify({ sessionId: sm.getSessionId(), sessionName: sm.getSessionName(),
          leafId: sm.getLeafId(), contextEstimate: ctx.getContextUsage() ?? null,
          activeCompactionId: active.find(({ sourceEntry }) => sourceEntry.type === "compaction")?.sourceEntry.id ?? null,
          usageScope: "All entries in this session, including compacted history and other branches in the file. Recorded cost is not a bill; zero does not prove the request was free.",
          usage: totals(sm.getEntries()), offset, totalActive: active.length,
          nextOffset: offset + entries.length < active.length ? offset + entries.length : null, entries: rows,
        }, null, 2));
      }
      if (params.action === "checkpoint") {
        if (!params.summary?.trim()) throw new Error("checkpoint requires a summary");
        return result("Checkpoint queued for this turn boundary; application is not yet confirmed.",
          { action: "checkpoint", summary: params.summary });
      }
      if (!params.entryId) throw new Error(`${params.action} requires entryId`);
      const active = params.action === "read" && params.original ? undefined
        : sm.buildSessionProjection().entries.find(({ sourceEntry, messages }) => sourceEntry.id === params.entryId && messages.length);
      if (params.action === "replace") {
        if (!params.text?.trim()) throw new Error("replace requires non-empty text");
        if (!active || !toolEntry(active)) throw new Error("replace requires an active historical tool result");
        return result(`Replacement for ${params.entryId} queued; application is not yet confirmed.`,
          { action: "replace", entryId: params.entryId, text: params.text });
      }
      const original = params.original ? sm.getEntry(params.entryId) : undefined;
      if (!original && !active) throw new Error(params.original ? "Original entry not found" : "Entry is not active; try original=true if you know its ID");
      const text = original ? originalText(original) : active!.messages.map(messageText).filter(Boolean).join("\n");
      const length = Math.min(params.limit ?? DEFAULT_MAX_BYTES / 4, DEFAULT_MAX_BYTES / 4);
      let end = Math.min(text.length, offset + length);
      if (end < text.length && /[\uD800-\uDBFF]/.test(text.charAt(end - 1))) end++;
      const range = text.slice(offset, end);
      const part = truncateHead(range);
      const next = offset + (part.truncated ? part.content.length + 1 : range.length);
      return result(`${original ? "Original" : "Active"} entry ${params.entryId}; offset ${offset} of ${text.length}.\n${part.content}${next < text.length ? `\n[Truncated; continue with offset=${next}]` : ""}`);
    },
  });

  pi.on("turn_end", (event, ctx) => {
    if (event.outcome !== "completed" || ctx.signal?.aborted) return;
    const batch = event.toolResults.flatMap((message) => {
      const plan = planOf(message);
      return plan ? [{ plan, callId: message.toolCallId }] : [];
    });
    if (!batch.length) return;
    const currentRound = new Set([event.messageEntryId, ...event.toolResultEntryIds]);
    const active = new Map(event.context.contextEntries.filter(({ messages }) => messages.length)
      .map((entry) => [entry.sourceEntry.id, entry]));
    const checkpoint = batch.findLast(({ plan }) => plan.action === "checkpoint");
    if (checkpoint?.plan.action === "checkpoint") {
      if (event.toolResultEntryIds.length !== event.toolResults.length
        || Array.from(currentRound).some((id) => !active.has(id))) return;
      return { entries: [...event.entries, { type: "compaction", summary: checkpoint.plan.summary,
        firstKeptEntryId: event.messageEntryId, details: { toolCallId: checkpoint.callId } }] };
    }
    const entries = [...event.entries];
    for (const { plan } of batch) {
      if (plan.action !== "replace" || currentRound.has(plan.entryId)) continue;
      const target = active.get(plan.entryId);
      if (!target || !toolEntry(target)) continue;
      entries.push({ type: "context_edit", targetId: plan.entryId, replacement: { content: plan.text } });
    }
    return { entries };
  });
}
