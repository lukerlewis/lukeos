import "server-only";
import { desc, eq, lt } from "drizzle-orm";
import { z } from "zod";
import { db, schema } from "@/db";
import { statusLabel, type Status } from "@/lib/task-fields";
import { defineOperation, type Actor } from "./define";
import { inspirationLabel } from "./inspiration";

const { activityLog, tasks, notes, artifacts, documents, cards, projects, skills, contextFiles, routines, archiveEntries, inspirationItems, whiteboards } = schema;

type ItemType = "task" | "note" | "artifact" | "document" | "card" | "project" | "skill" | "context" | "routine" | "entry" | "inspiration" | "whiteboard";

/** One line of the activity log. */
export type ActivityEntry = {
  id: string;
  at: Date;
  name: string;
  routine: string | null;
  tool: string;
  summary: string;
  item: { type: ItemType; id: string } | null;
};

/** Tools that only look at things. They aren't logged, or the log would fill up with lookups. */
export const isLookup = (tool: string) => /^(get|list)_/.test(tool) || tool === "search";

const columnLabel: Record<string, string> = {
  today: "Today",
  tomorrow: "Tomorrow",
  this_week: "This week",
  this_month: "This month",
  later: "Later",
};

const fieldLabel: Record<string, string> = {
  title: "title",
  projectId: "project",
  status: "status",
  bucket: "list",
  dueDate: "due date",
  priority: "priority",
  effort: "focus type",
  area: "area",
  timeOfDay: "time of day",
  lane: "signal or noise",
  repeat: "repeat",
  notes: "notes",
  content: "text",
  name: "name",
  color: "colour",
  description: "description",
  body: "instructions",
  instructions: "instructions",
  frequency: "schedule",
  time: "time",
  days: "days",
  dayOfMonth: "day of the month",
  skillId: "skill",
  enabled: "on",
  pinned: "pin",
  story: "story",
  size: "size",
  stage: "stage",
  company: "company",
  role: "role",
  period: "when",
  outcome: "outcome",
  confidential: "confidential",
};

const quote = (title: string | null | undefined) => {
  const t = (title ?? "").trim() || "Untitled";
  return `“${t.length > 60 ? `${t.slice(0, 59)}…` : t}”`;
};

const kindLabel = (type: ItemType) =>
  type === "skill" ? "skill" : type === "context" ? "context file" : type === "entry" ? "Work archive entry" : type === "inspiration" ? "Inspiration item" : type;

const changed = (input: Record<string, unknown>) =>
  Object.keys(input)
    .filter((k) => k !== "id" && input[k] !== undefined && fieldLabel[k])
    .map((k) => fieldLabel[k]);

async function titleOf(type: ItemType, id: unknown) {
  if (typeof id !== "string") return null;
  try {
    if (type === "project") {
      const [row] = await db.select({ t: projects.name }).from(projects).where(eq(projects.id, id)).limit(1);
      return row?.t ?? null;
    }
    if (type === "inspiration") {
      const [row] = await db
        .select({ title: inspirationItems.title, kind: inspirationItems.kind, body: inspirationItems.body, fileName: inspirationItems.fileName })
        .from(inspirationItems)
        .where(eq(inspirationItems.id, id))
        .limit(1);
      return row ? inspirationLabel(row) : null;
    }
    const table =
      type === "task"
        ? tasks
        : type === "card"
          ? cards
        : type === "document"
          ? documents
        : type === "note"
          ? notes
          : type === "skill"
            ? skills
            : type === "context"
              ? contextFiles
            : type === "routine"
              ? routines
              : type === "entry"
                ? archiveEntries
                : type === "whiteboard"
                  ? whiteboards
                  : artifacts;
    const [row] = await db.select({ t: table.title }).from(table).where(eq(table.id, id)).limit(1);
    return row?.t ?? null;
  } catch {
    return null;
  }
}

/**
 * Some tools only return an id (deletes, Trash), so the thing's name has to be
 * read before it runs, while it still exists.
 */
export async function titleBefore(tool: string, input: Record<string, unknown>) {
  switch (tool) {
    case "delete_task":
      return titleOf("task", input.id);
    case "delete_note":
      return titleOf("note", input.id);
    case "delete_document":
      return titleOf("document", input.id);
    case "delete_card":
      return titleOf("card", input.id);
    case "attach_to_card":
    case "detach_from_card":
      return titleOf("card", input.cardId);
    case "delete_project":
      return titleOf("project", input.id);
    case "delete_artifact":
      return titleOf("artifact", input.id);
    case "delete_skill":
      return titleOf("skill", input.id);
    case "delete_context":
      return titleOf("context", input.id);
    case "delete_routine":
      return titleOf("routine", input.id);
    case "delete_archive_entry":
      return titleOf("entry", input.id);
    case "update_whiteboard":
    case "delete_whiteboard":
    case "add_whiteboard_items":
    case "update_whiteboard_items":
    case "delete_whiteboard_items":
    case "set_whiteboard_items":
      return titleOf("whiteboard", input.id);
    case "add_archive_link":
    case "add_archive_file":
      return titleOf("entry", input.entryId);
    case "update_inspiration":
    case "delete_inspiration":
      return titleOf("inspiration", input.id);
    case "restore_from_trash":
    case "delete_forever":
      return titleOf(input.type as ItemType, input.id);
    default:
      return null;
  }
}

type Described = { summary: string; item?: { type: ItemType; id: string } } | null;

type Named = { id: string; title?: string; name?: string; format?: string; project?: { name: string } | null };

/** A very short line saying what a tool call did, e.g. Moved task “Call Mum” to This week. */
export function describe(tool: string, input: Record<string, unknown>, result: unknown, before: string | null): Described {
  const r = (result ?? {}) as Record<string, unknown>;
  const task = r as unknown as Named;
  const inProject = (x: Named) => (x.project?.name ? ` in ${x.project.name}` : "");

  switch (tool) {
    case "create_task":
      return { summary: `Added task ${quote(task.title)}${inProject(task)}`, item: { type: "task", id: task.id } };
    case "update_task": {
      const fields = changed(input);
      const onlyStatus = fields.length === 1 && fields[0] === "status";
      const summary = onlyStatus
        ? `Marked task ${quote(task.title)} as ${statusLabel[input.status as Status] ?? input.status}`
        : `Edited task ${quote(task.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`;
      return { summary, item: { type: "task", id: task.id } };
    }
    case "move_task": {
      if (!r.moved) return null;
      const t = r.task as Named;
      const to = String(input.to);
      const where = columnLabel[to] ?? statusLabel[to as Status] ?? to;
      return { summary: `Moved task ${quote(t.title)} to ${where}`, item: { type: "task", id: t.id } };
    }
    case "delete_task":
      return { summary: `Moved task ${quote(before)} to Trash`, item: { type: "task", id: String(input.id) } };

    case "create_project":
      return { summary: `Created project ${quote(task.name)}`, item: { type: "project", id: task.id } };
    case "update_project": {
      const fields = changed(input);
      const summary =
        fields.length === 1 && fields[0] === "name"
          ? `Renamed project to ${quote(task.name)}`
          : `Edited project ${quote(task.name)}${fields.length ? ` (${fields.join(", ")})` : ""}`;
      return { summary, item: { type: "project", id: task.id } };
    }
    case "delete_project":
      return { summary: `Moved project ${quote(before)} to Trash`, item: { type: "project", id: String(input.id) } };

    case "create_note":
      return {
        summary: `${task.format === "html" ? "Saved page" : "Wrote note"} ${quote(task.title)}${inProject(task)}`,
        item: { type: "note", id: task.id },
      };
    case "update_note": {
      const fields = changed(input);
      const summary =
        typeof input.append === "string" && input.append.trim() && fields.length === 0
          ? `Added to note ${quote(task.title)}`
          : fields.length === 1 && fields[0] === "pin"
            ? `${input.pinned ? "Pinned" : "Unpinned"} note ${quote(task.title)}`
            : `Edited note ${quote(task.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`;
      return { summary, item: { type: "note", id: task.id } };
    }
    case "create_document":
      return { summary: `Wrote document ${quote(task.title)}${inProject(task)}`, item: { type: "document", id: task.id } };
    case "update_document": {
      const fields = changed(input);
      const summary =
        typeof input.append === "string" && input.append.trim() && fields.length === 0
          ? `Added to document ${quote(task.title)}`
          : `Edited document ${quote(task.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`;
      return { summary, item: { type: "document", id: task.id } };
    }
    case "set_up_pipeline":
    case "add_pipeline_column":
    case "update_pipeline_column":
    case "delete_pipeline_column": {
      const p = r as { project?: { id: string; name: string } };
      if (!p.project) return null;
      const what =
        tool === "set_up_pipeline"
          ? "Started a pipeline on"
          : tool === "add_pipeline_column"
            ? `Added column ${quote(String(input.name))} to the pipeline in`
            : tool === "update_pipeline_column"
              ? "Changed a pipeline column in"
              : "Deleted a pipeline column in";
      return { summary: `${what} ${quote(p.project.name)}`, item: { type: "project", id: p.project.id } };
    }
    case "create_card":
      return { summary: `Added card ${quote(task.title)}${inProject(task)}`, item: { type: "card", id: task.id } };
    case "update_card": {
      const fields = changed(input).concat(input.column !== undefined ? ["column"] : []);
      return { summary: `Edited card ${quote(task.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`, item: { type: "card", id: task.id } };
    }
    case "move_card": {
      if (!r.moved) return null;
      const c = r.card as Named & { column?: { name: string } | null };
      return { summary: `Moved card ${quote(c.title)} to ${c.column?.name ?? String(input.to)}`, item: { type: "card", id: c.id } };
    }
    case "delete_card":
      return { summary: `Moved card ${quote(before)} to Trash`, item: { type: "card", id: String(input.id) } };
    case "approve_card": {
      const c = r as Named & { column?: { name: string } | null };
      return { summary: `Approved idea ${quote(c.title)}, moved to ${c.column?.name ?? "the next column"}`, item: { type: "card", id: c.id } };
    }
    case "reject_card":
      return { summary: `Rejected idea ${quote(String(r.title))}` };
    case "unreject_card":
      return { summary: `Brought back rejected idea ${quote(task.title)}`, item: { type: "card", id: task.id } };
    case "attach_to_card":
    case "detach_from_card": {
      const kind = { task: "a task", document: "a document", note: "a note", inspiration: "an Inspiration item", entry: "a Work archive entry" }[String(input.type)] ?? "something";
      return {
        summary: tool === "attach_to_card" ? `Attached ${kind} to card ${quote(before)}` : `Took ${kind} off card ${quote(before)}`,
        item: { type: "card", id: String(input.cardId) },
      };
    }
    case "delete_document":
      return { summary: `Moved document ${quote(before)} to Trash`, item: { type: "document", id: String(input.id) } };
    case "delete_note":
      return { summary: `Moved note ${quote(before)} to Trash`, item: { type: "note", id: String(input.id) } };
    case "create_artifact": {
      const a = r as unknown as Named & { parts?: number };
      return { summary: `Made ${a.format === "html" ? "page" : "artifact"} ${quote(a.title)}${inProject(a)}`, item: { type: "artifact", id: a.id } };
    }
    case "update_artifact": {
      const a = r as unknown as Named & { version: number; shown?: { note: string | null } };
      const newVersion = input.content !== undefined || input.parts !== undefined;
      const fields = changed(input).filter((f) => f !== "text");
      const summary = newVersion
        ? `Updated artifact ${quote(a.title)} to version ${a.version}${a.shown?.note ? ` (${a.shown.note.slice(0, 80)})` : ""}`
        : `Edited artifact ${quote(a.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`;
      return { summary, item: { type: "artifact", id: a.id } };
    }
    case "delete_artifact":
      return { summary: `Moved artifact ${quote(before)} to Trash`, item: { type: "artifact", id: String(input.id) } };
    case "create_skill":
      return { summary: `Added skill ${quote(task.title)}`, item: { type: "skill", id: task.id } };
    case "update_skill": {
      const fields = changed(input);
      return { summary: `Edited skill ${quote(task.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`, item: { type: "skill", id: task.id } };
    }
    case "delete_skill":
      return { summary: `Moved skill ${quote(before)} to Trash`, item: { type: "skill", id: String(input.id) } };
    case "create_context":
      return { summary: `Added context file ${quote(task.title)}`, item: { type: "context", id: task.id } };
    case "update_context": {
      const fields = changed(input).map((f) => (f === "instructions" ? "text" : f));
      return {
        summary: `Edited context file ${quote(task.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`,
        item: { type: "context", id: task.id },
      };
    }
    case "delete_context":
      return { summary: `Moved context file ${quote(before)} to Trash`, item: { type: "context", id: String(input.id) } };
    case "create_routine":
      return { summary: `Added routine ${quote(task.title)}`, item: { type: "routine", id: task.id } };
    case "update_routine": {
      const fields = changed(input);
      const onOff = fields.length === 1 && fields[0] === "on";
      const summary = onOff
        ? `Turned routine ${quote(task.title)} ${input.enabled ? "on" : "off"}`
        : `Edited routine ${quote(task.title)}${fields.length ? ` (${fields.join(", ")})` : ""}`;
      return { summary, item: { type: "routine", id: task.id } };
    }
    case "delete_routine":
      return { summary: `Moved routine ${quote(before)} to Trash`, item: { type: "routine", id: String(input.id) } };
    case "create_whiteboard":
      return { summary: `Made whiteboard ${quote(task.title)}`, item: { type: "whiteboard", id: task.id } };
    case "update_whiteboard":
      return {
        summary:
          input.title === undefined
            ? `Changed whiteboard ${quote(before)}'s project`
            : `Renamed whiteboard ${quote(before)} to ${quote(String(input.title))}`,
        item: { type: "whiteboard", id: String(input.id) },
      };
    case "delete_whiteboard":
      return { summary: `Moved whiteboard ${quote(before)} to Trash`, item: { type: "whiteboard", id: String(input.id) } };
    case "add_whiteboard_items":
    case "update_whiteboard_items":
    case "delete_whiteboard_items":
    case "set_whiteboard_items": {
      const n = Array.isArray(input.items) ? input.items.length : Array.isArray(input.changes) ? input.changes.length : Array.isArray(input.ids) ? input.ids.length : 0;
      const verb = tool.startsWith("add") ? "Added" : tool.startsWith("delete") ? "Removed" : tool.startsWith("set") ? "Redrew" : "Changed";
      const what = tool.startsWith("set") ? "" : ` ${n} item${n === 1 ? "" : "s"} ${tool.startsWith("delete") ? "from" : "on"}`;
      return { summary: `${verb}${what} whiteboard ${quote(before)}`, item: { type: "whiteboard", id: String(input.id) } };
    }
    case "start_routine_run": {
      const run = r as { routine?: { id: string; title: string } };
      if (!run.routine) return null;
      return { summary: `Started routine ${quote(run.routine.title)}`, item: { type: "routine", id: run.routine.id } };
    }
    case "finish_routine_run": {
      const run = r as { routine?: { id: string; title: string } | null; status?: string };
      if (!run.routine) return null;
      const verb = run.status === "failed" ? "Couldn't finish" : "Finished";
      return { summary: `${verb} routine ${quote(run.routine.title)}`, item: { type: "routine", id: run.routine.id } };
    }
    case "create_archive_entry":
      return { summary: `Added ${quote(task.title)} to the Work archive`, item: { type: "entry", id: task.id } };
    case "update_archive_entry": {
      const fields = changed(input);
      const summary =
        typeof input.append === "string" && input.append.trim() && fields.length === 0
          ? `Added to ${quote(task.title)} in the Work archive`
          : `Edited ${quote(task.title)} in the Work archive${fields.length ? ` (${fields.join(", ")})` : ""}`;
      return { summary, item: { type: "entry", id: task.id } };
    }
    case "delete_archive_entry":
      return { summary: `Moved ${quote(before)} from the Work archive to Trash`, item: { type: "entry", id: String(input.id) } };
    case "add_archive_link":
    case "add_archive_file":
      return {
        summary: `Added ${tool === "add_archive_link" ? "a link" : "a file"} ${quote((r as { name?: string }).name)} to ${quote(before)}`,
        item: { type: "entry", id: String(input.entryId) },
      };
    case "remove_archive_file": {
      const f = r as { name?: string; entryId?: string };
      return { summary: `Removed ${quote(f.name)} from a Work archive entry`, item: f.entryId ? { type: "entry", id: f.entryId } : undefined };
    }
    case "add_inspiration": {
      const i = r as { id: string; title?: string; kind?: string };
      return { summary: `Saved ${i.title ? quote(i.title) : `a ${i.kind === "text" ? "quote" : (i.kind ?? "thing")}`} to Inspiration`, item: { type: "inspiration", id: i.id } };
    }
    case "update_inspiration": {
      const i = r as { id: string; title?: string; tags?: string[] };
      const name = quote(i.title || before);
      const tagging = (input.tags !== undefined || input.addTags !== undefined || input.summary !== undefined) && !input.title && !input.note;
      return {
        summary: tagging ? `Tagged ${name} in Inspiration${i.tags?.length ? ` (${i.tags.slice(0, 5).join(", ")})` : ""}` : `Edited ${name} in Inspiration`,
        item: { type: "inspiration", id: i.id },
      };
    }
    case "update_inspirations": {
      const n = ((r.updated as unknown[]) ?? []).length;
      return { summary: `Tagged ${n} ${n === 1 ? "thing" : "things"} in Inspiration` };
    }
    case "add_link":
    case "update_link":
    case "delete_link": {
      const l = r as { title?: string | null; url?: string; projectId?: string };
      const pin = tool === "update_link" && Object.keys(input).length === 2 && typeof input.pinned === "boolean";
      const verb =
        tool === "add_link" ? "Added link" : pin ? (input.pinned ? "Pinned link" : "Unpinned link") : tool === "update_link" ? "Edited link" : "Removed link";
      return { summary: `${verb} ${quote(l.title || l.url)}`, item: l.projectId ? { type: "project", id: l.projectId } : undefined };
    }
    case "delete_inspiration":
      return { summary: `Moved ${quote(before)} from Inspiration to Trash`, item: { type: "inspiration", id: String(input.id) } };
    case "set_check_in_times":
      return { summary: `Changed check-in times to ${String((r as { checkIns?: string }).checkIns ?? "")}` };
    case "copy_artifact_to_note":
      return { summary: `Copied an artifact into note ${quote(task.title)}`, item: { type: "note", id: task.id } };
    case "add_comment":
    case "reply_to_comment":
    case "resolve_comment": {
      const c = r as { target?: { type: "note" | "artifact" | "document" | "task" | "entry" | "card" | "whiteboard"; id: string; title: string } };
      if (!c.target) return null;
      const on = `${kindLabel(c.target.type)} ${quote(c.target.title)}`;
      const summary =
        tool === "add_comment"
          ? `Commented on ${on}`
          : tool === "reply_to_comment"
            ? `Replied to a comment on ${on}`
            : input.resolved === false
              ? `Reopened a comment on ${on}`
              : `Resolved a comment on ${on}`;
      return { summary, item: { type: c.target.type, id: c.target.id } };
    }
    case "delete_comment":
      return { summary: "Deleted a comment" };
    case "resolve_mention": {
      const m = r as {
        where?: { type: string; id: string; title: string; on: { type: "note" | "artifact" | "document" | "task" | "entry" | "card" | "whiteboard"; id: string; title: string } | null };
      };
      if (!m.where) return null;
      const verb = input.resolved === false ? "Reopened" : "Dealt with";
      const on = m.where.on ? `a comment on ${quote(m.where.on.title)}` : `${m.where.type} ${quote(m.where.title)}`;
      const item =
        m.where.on ? { type: m.where.on.type, id: m.where.on.id } : m.where.type === "comment" ? undefined : { type: m.where.type as "note" | "task", id: m.where.id };
      return { summary: `${verb} an @claude request in ${on}`, item };
    }
    case "save_image":
      return { summary: input.alt ? `Saved a photo (${String(input.alt).slice(0, 60)})` : "Saved a photo" };

    case "restore_from_trash": {
      const type = input.type as ItemType;
      return { summary: `Brought back ${kindLabel(type)} ${quote(before)} from Trash`, item: { type, id: String(input.id) } };
    }
    case "delete_forever":
      return { summary: `Deleted ${kindLabel(input.type as ItemType)} ${quote(before)} forever` };
    case "empty_trash": {
      const c = (r.deletedForever ?? {}) as Record<string, number>;
      const n = (c.tasks ?? 0) + (c.notes ?? 0) + (c.artifacts ?? 0) + (c.documents ?? 0) + (c.cards ?? 0) + (c.projects ?? 0) + (c.skills ?? 0) + (c.context ?? 0) + (c.routines ?? 0) + (c.entries ?? 0) + (c.inspiration ?? 0);
      return { summary: `Emptied Trash (${n} ${n === 1 ? "item" : "items"})` };
    }

    case "mark_from_claude_seen":
      return { summary: "Cleared the New markers in Agents" };
    case "set_time_zone":
      return { summary: `Set your time zone to ${input.timeZone}` };
    case "update_tasks":
    case "move_tasks":
    case "delete_tasks":
    case "update_notes":
    case "delete_notes":
    case "update_artifacts":
    case "delete_artifacts": {
      const out = r as { count?: number; titles?: string[]; project?: string | null };
      const n = out.count ?? 0;
      if (n === 0) return null;
      const kind = tool.endsWith("tasks") ? "task" : tool.endsWith("notes") ? "note" : "artifact";
      const things = `${n} ${kind}${n === 1 ? "" : "s"}`;
      const names = (out.titles ?? []).slice(0, 3).map(quote).join(", ") + (n > 3 ? ", …" : "");
      let action: string;
      if (tool.startsWith("delete_")) action = `Moved ${things} to Trash`;
      else if (tool === "move_tasks") {
        const to = String(input.to);
        action = `Moved ${things} to ${columnLabel[to] ?? statusLabel[to as Status] ?? to}`;
      } else {
        const fields = changed(input);
        action =
          fields.length === 1 && fields[0] === "project"
            ? out.project
              ? `Moved ${things} to ${out.project}`
              : `Took ${things} out of their project`
            : fields.length === 1 && fields[0] === "pin"
              ? `${input.pinned ? "Pinned" : "Unpinned"} ${things}`
              : fields.length === 1 && fields[0] === "status"
              ? `Marked ${things} as ${statusLabel[input.status as Status] ?? input.status}`
              : `Edited ${things} (${fields.join(", ")})`;
      }
      return { summary: `${action}: ${names}` };
    }
    case "send_message": {
      const text = String(input.text ?? "").replace(/\s+/g, " ").trim();
      const n = Array.isArray(input.attachments) ? input.attachments.length : 0;
      const files = n ? `${n} ${n === 1 ? "attachment" : "attachments"}` : "";
      return { summary: text ? `Sent you a message: ${quote(text)}${files ? ` (with ${files})` : ""}` : `Sent you ${files}` };
    }
    case "edit_message":
      return { summary: `Edited a message to you: ${quote(String(input.text ?? "").replace(/\s+/g, " ").trim())}` };
    case "unsend_message":
      return { summary: "Unsent a message to you" };
    case "mark_messages_read":
      return null;
    case "log_focus_session": {
      const minutes = Math.round(Number(input.seconds ?? 0) / 60);
      const label = typeof input.label === "string" && input.label.trim() ? ` on ${quote(input.label.trim())}` : "";
      return { summary: `Logged ${minutes} min of focus${label}` };
    }
    case "update_focus_session":
      return { summary: "Edited a focus session" };
    case "delete_focus_session":
      return { summary: "Deleted a focus session" };
    case "update_focus_settings":
      return { summary: "Changed your pomodoro lengths" };
    case "update_scratch_pad":
      return { summary: "Edited your sprint scratch pad" };
    case "add_episode": {
      const out = r as { title?: string; alreadyAdded?: boolean };
      return out.alreadyAdded ? null : { summary: `Added ${quote(out.title)} to Music` };
    }
    case "update_episode":
      return { summary: `Edited ${quote((r as { title?: string }).title)} in Music` };
    case "delete_episode":
      return { summary: `Deleted ${quote((r as { title?: string }).title)} from Music` };
    case "create_playlist":
      return { summary: `Made the playlist ${quote((r as { title?: string }).title)}` };
    case "update_playlist":
    case "add_to_playlist":
    case "remove_from_playlist":
      return { summary: `Changed the playlist ${quote((r as { title?: string }).title)}` };
    case "delete_playlist":
      return { summary: `Deleted the playlist ${quote((r as { title?: string }).title)}` };
    case "set_dashboard_view":
      return { summary: "Changed how your dashboard looks" };
    case "sync_health":
      return { summary: "Synced Fitbit health data" };
    case "disconnect_health":
      return { summary: "Disconnected Fitbit from Health" };
    case "follow_x_person":
      return { summary: `Followed @${(r as { handle?: string }).handle} in the X feed` };
    case "update_x_person":
      return { summary: `Updated @${(r as { handle?: string }).handle} in the X feed` };
    case "unfollow_x_person":
      return { summary: `Unfollowed @${(r as { handle?: string }).handle} in the X feed` };
    case "save_x_posts": {
      const n = (r as { added?: number }).added ?? 0;
      return n ? { summary: `Saved ${n} new X ${n === 1 ? "post" : "posts"}` } : null;
    }
    case "delete_x_post":
      return { summary: "Removed a post from the X feed" };
    case "write_x_reply":
      return { summary: (r as { kind?: string }).kind === "quote" ? "Drafted an X quote post" : "Drafted an X reply" };
    case "update_x_reply":
      return { summary: "Edited a drafted X reply" };
    case "delete_x_reply":
      return { summary: "Cancelled an X reply" };
    case "mark_x_reply_sent":
      return { summary: (r as { kind?: string }).kind === "quote" ? "Posted a quote post on X" : "Posted a reply on X" };
    case "mark_x_reply_failed":
      return { summary: "Couldn't post a reply on X" };
    case "mark_x_feed_seen":
    case "set_x_post_caught_up":
    case "list_x_actions_to_do":
      return null;
    case "set_x_post_action": {
      const a = r as { kind?: string; on?: boolean };
      const verb = { like: "Liked", repost: "Reposted", bookmark: "Bookmarked" }[a.kind ?? ""] ?? "Changed";
      return { summary: a.on ? `${verb} an X post (posts at the next check-in)` : `Undid a ${a.kind} on an X post` };
    }
    case "mark_x_action_done":
      return { summary: "Did a like, repost or bookmark on X" };
    case "mark_x_action_failed":
      return { summary: "Couldn't do a like, repost or bookmark on X" };
    case "list_x_follows_to_do":
    case "list_x_engagement_totals":
      return null;
    case "save_x_engagements": {
      const a = r as { added?: number; people?: string[] };
      return a.added ? { summary: `Noted ${a.added} ${a.added === 1 ? "reply" : "replies"} to Luke on X from ${a.people?.map((h) => "@" + h).join(", ")}` } : null;
    }
    case "set_x_follow":
      return { summary: input.on ? "Followed someone on X (happens at the next check-in)" : "Unfollowed someone on X (happens at the next check-in)" };
    case "mark_x_follow_done":
      return { summary: input.following ? "Followed someone on X" : "Unfollowed someone on X" };
    case "mark_x_follow_failed":
      return { summary: "Couldn't follow or unfollow someone on X" };
    case "get_content_turned_down":
    case "mark_package_seen":
      return null;
    case "create_package":
      return { summary: `${(r as { stage?: string }).stage === "idea" ? "Suggested the content idea" : "Added the content package"} ${quote((r as { title?: string }).title)}` };
    case "update_package":
    case "add_package_ideas":
    case "update_package_idea":
    case "delete_package_idea":
    case "save_draft":
    case "delete_draft":
    case "update_format":
      return { summary: `Worked on the content package ${quote((r as { title?: string }).title)}` };
    case "answer_content_ask":
      return { summary: `Did a Content ask: ${(r as { reply?: string }).reply ?? ""}`.slice(0, 200) };
    case "save_radar_stories": {
      const n = (r as { added?: number }).added ?? 0;
      return n ? { summary: `Added ${n} ${n === 1 ? "story" : "stories"} to Radar` } : null;
    }
    case "send_test_notification":
      return { summary: "Sent a test notification" };
    case "update_whiteboard_settings":
      return { summary: `Turned whiteboard snapping ${input.snap === false ? "off" : "on"}` };
    default:
      return { summary: `Used ${tool.replace(/_/g, " ")}` };
  }
}

/** Writes one line to the log. Never fails the tool call it's describing. */
export async function logActivity(
  actor: Actor & { kind: "agent" },
  tool: string,
  input: Record<string, unknown>,
  result: unknown,
  before: string | null,
) {
  try {
    const line = describe(tool, input, result, before);
    if (!line) return;
    await db.insert(activityLog).values({
      agentName: actor.name,
      routine: actor.routine ?? null,
      tool,
      summary: line.summary,
      itemType: line.item?.type ?? null,
      itemId: line.item?.id ?? null,
    });
  } catch (err) {
    console.error(`[activity] couldn't log ${tool}`, err);
  }
}

/** The log, newest first. */
export async function listActivity(filter: { limit?: number; before?: Date } = {}): Promise<ActivityEntry[]> {
  const rows = await db
    .select()
    .from(activityLog)
    .where(filter.before ? lt(activityLog.at, filter.before) : undefined)
    .orderBy(desc(activityLog.at))
    .limit(filter.limit ?? 100);
  return rows.map((row) => ({
    id: row.id,
    at: row.at,
    name: row.agentName,
    routine: row.routine,
    tool: row.tool,
    summary: row.summary,
    item: row.itemType && row.itemId ? { type: row.itemType as ItemType, id: row.itemId } : null,
  }));
}

export const activityOperations = {
  list_activity: defineOperation({
    name: "list_activity",
    description:
      "The activity log: a short line for each change Claude has made in LukeOS through this connector (adding, editing, moving, deleting), with the time, newest first. Lookups aren't logged.",
    input: z.object({ limit: z.number().int().min(1).max(200).optional() }),
    run: async ({ limit }) => listActivity({ limit }),
  }),
};
