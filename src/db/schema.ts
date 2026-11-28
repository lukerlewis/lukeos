import { sql } from "drizzle-orm";
import type { Item as WhiteboardItem } from "@/lib/whiteboard";
import { boolean, customType, date, index, integer, jsonb, pgTable, primaryKey, text, timestamp, unique, uniqueIndex, uuid, type AnyPgColumn } from "drizzle-orm/pg-core";

const bytea = customType<{ data: Buffer }>({ dataType: () => "bytea" });

/** A passkey (Face ID, Touch ID, Windows Hello...) that can sign in to LukeOS. */
export const passkeys = pgTable("passkeys", {
  id: text("id").primaryKey(), // credential ID, base64url
  publicKey: text("public_key").notNull(), // base64url
  counter: integer("counter").notNull().default(0),
  transports: text("transports"), // comma separated
  deviceName: text("device_name").notNull(),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  lastUsedAt: timestamp("last_used_at", { withTimezone: true }),
});

/** A signed-in browser. The cookie holds a random token; we only store its hash. */
export const sessions = pgTable("sessions", {
  id: text("id").primaryKey(), // sha256(token), hex
  passkeyId: text("passkey_id"),
  userAgent: text("user_agent"),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
});

/** One-time WebAuthn challenges, valid for a few minutes. */
export const authChallenges = pgTable("auth_challenges", {
  id: text("id").primaryKey(),
  challenge: text("challenge").notNull(),
  purpose: text("purpose").notNull(), // "register" | "login"
  expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
});

/**
 * Who made something: Luke in the app, or Claude (with the routine's name if
 * a routine did it). Shared by everything Luke and Claude can create.
 */
const madeBy = {
  createdByKind: text("created_by_kind").notNull().default("user"), // "user" | "agent"
  createdByName: text("created_by_name"), // e.g. "Claude"
  createdByRoutine: text("created_by_routine"),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  updatedAt: timestamp("updated_at", { withTimezone: true }).notNull().defaultNow(),
  // Set when moved to Trash; items are kept for 30 days.
  deletedAt: timestamp("deleted_at", { withTimezone: true }),
};

/** A piece of work that holds tasks and notes. */
export const projects = pgTable("projects", {
  id: uuid("id").primaryKey().defaultRandom(),
  name: text("name").notNull(),
  color: text("color").notNull(),
  /** Always "work" (Life has no projects). Its tasks are in the same one. */
  area: text("area").notNull().default("work"),
  ...madeBy,
});

/**
 * A column in a project's pipeline (e.g. Ideas, Drafting, Published), in
 * order. A project has a pipeline once it has columns; Luke adds, renames,
 * reorders and deletes them. Deleting one moves its cards to another first.
 */
export const pipelineColumns = pgTable(
  "pipeline_columns",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    projectId: uuid("project_id")
      .notNull()
      .references(() => projects.id, { onDelete: "cascade" }),
    name: text("name").notNull(),
    position: integer("position").notNull(),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
    updatedAt: timestamp("updated_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("pipeline_columns_project_idx").on(t.projectId)],
);

/**
 * A card in a project's pipeline: a piece of work moving through the columns,
 * like "LinkedIn post about X". Not a task: it stays out of Luke's lists, but
 * it can hold tasks (tasks.card_id) and have documents, notes, Inspiration
 * items and Work archive entries attached (card_attachments).
 */
export const cards = pgTable(
  "cards",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    projectId: uuid("project_id")
      .notNull()
      .references(() => projects.id, { onDelete: "cascade" }),
    columnId: uuid("column_id").references(() => pipelineColumns.id, { onDelete: "set null" }),
    title: text("title").notNull(),
    notes: text("notes"),
    /** Order within its column: lowest first. A card moved to a column goes to the end. */
    position: integer("position").notNull().default(0),
    /** The day it's planned for (e.g. when a post goes out), YYYY-MM-DD. Places it on the pipeline's Calendar. */
    date: date("date"),
    /**
     * Set when Luke rejects a suggested idea from the Inbox column. The card is
     * hidden everywhere but kept, so Claude knows not to suggest it again.
     */
    rejectedAt: timestamp("rejected_at", { withTimezone: true }),
    rejectReason: text("reject_reason"),
    ...madeBy,
  },
  (t) => [index("cards_project_idx").on(t.projectId), index("cards_column_idx").on(t.columnId)],
);

/** Something attached to a card: a document, note, Inspiration item or Work archive entry. (Tasks use tasks.card_id.) */
export const cardAttachments = pgTable(
  "card_attachments",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    cardId: uuid("card_id")
      .notNull()
      .references(() => cards.id, { onDelete: "cascade" }),
    itemType: text("item_type").notNull(), // "document" | "note" | "inspiration" | "entry"
    itemId: uuid("item_id").notNull(),
    createdByKind: madeBy.createdByKind,
    createdByName: madeBy.createdByName,
    createdByRoutine: madeBy.createdByRoutine,
    createdAt: madeBy.createdAt,
  },
  (t) => [unique("card_attachments_once").on(t.cardId, t.itemType, t.itemId), index("card_attachments_item_idx").on(t.itemType, t.itemId)],
);

/** A task. Everything except the title is optional. */
export const tasks = pgTable(
  "tasks",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    projectId: uuid("project_id").references(() => projects.id, { onDelete: "set null" }),
    /** The pipeline card it belongs to, if any. It still shows in Luke's lists like any task. */
    cardId: uuid("card_id").references(() => cards.id, { onDelete: "set null" }),
    title: text("title").notNull(),
    status: text("status").notNull().default("todo"), // "todo" | "doing" | "done"
    dueDate: date("due_date"), // YYYY-MM-DD, no time of day
    /** Which list it's in: "today" | "tomorrow" | "this_week" | "later". Set by hand, separate from the due date. */
    bucket: text("bucket").notNull().default("today"),
    priority: text("priority"), // "low" | "medium" | "high"
    effort: text("effort"), // focus type: "shallow" | "focus" | "deep"
    /** "work" or "life". A task in a project is always in its project's one. */
    area: text("area").notNull().default("life"),
    /** Life's Today is split into "morning" | "day" | "evening". Repeats carry it on. */
    timeOfDay: text("time_of_day").notNull().default("day"),
    /** Work's Today is split into "signal" | "noise". New tasks start in noise; repeats carry it on. */
    lane: text("lane").notNull().default("noise"),
    notes: text("notes"),
    repeat: text("repeat"), // "daily" | "weekdays" | "weekly" | "monthly" | "yearly" | "every_2_days" (any every_N_days/weeks/months/years)
    /** A repeating task that's done: the next one it made, so un-ticking it can take that back. */
    repeatNextId: uuid("repeat_next_id"),
    completedAt: timestamp("completed_at", { withTimezone: true }),
    ...madeBy,
  },
  (t) => [index("tasks_project_idx").on(t.projectId), index("tasks_due_idx").on(t.dueDate), index("tasks_card_idx").on(t.cardId)],
);

/**
 * A folder in Notes. One level only (no folders inside folders), and a note
 * sits in at most one. A folder can be attached to a project, so its notes
 * show on that project too. Deleting a folder keeps its notes: they become
 * unfiled.
 */
export const noteFolders = pgTable("note_folders", {
  id: uuid("id").primaryKey().defaultRandom(),
  name: text("name").notNull(),
  projectId: uuid("project_id").references(() => projects.id, { onDelete: "set null" }),
  createdByKind: madeBy.createdByKind,
  createdByName: madeBy.createdByName,
  createdByRoutine: madeBy.createdByRoutine,
  createdAt: madeBy.createdAt,
  updatedAt: madeBy.updatedAt,
});

/**
 * A note: Luke's own page of writing, inside a project or on its own.
 * Markdown (headings, lists, checklists, links, photos), or occasionally a
 * finished HTML page. What Claude makes on its own goes in artifacts instead.
 */
export const notes = pgTable(
  "notes",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    projectId: uuid("project_id").references(() => projects.id, { onDelete: "set null" }),
    /** The folder it's filed in, if any. */
    folderId: uuid("folder_id").references(() => noteFolders.id, { onDelete: "set null" }),
    title: text("title").notNull().default(""),
    content: text("content").notNull().default(""),
    format: text("format").notNull().default("markdown"), // "markdown" | "html"
    /** "note", or "scratchpad" for the one scratch pad on the dashboard, which stays out of Notes. */
    kind: text("kind").notNull().default("note"),
    /** When Luke pinned it to the top of his notes; null when it isn't pinned. */
    pinnedAt: timestamp("pinned_at", { withTimezone: true }),
    ...madeBy,
  },
  (t) => [index("notes_project_idx").on(t.projectId), index("notes_folder_idx").on(t.folderId), index("notes_updated_idx").on(t.updatedAt)],
);

/**
 * A document: a printable page, like Google Docs, written by Luke or Claude
 * and exported as a PDF. Stored as Markdown, so Claude reads and writes the
 * same text. Unlike notes (Luke's quick writing), documents are finished
 * pieces of work, and they're where Claude puts what it makes for Luke.
 */
export const documents = pgTable(
  "documents",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    projectId: uuid("project_id").references(() => projects.id, { onDelete: "set null" }),
    title: text("title").notNull().default(""),
    content: text("content").notNull().default(""),
    /** When Claude last made or changed it, for the New count in the sidebar. */
    claudeChangedAt: timestamp("claude_changed_at", { withTimezone: true }),
    /** When Luke pinned it above his documents; null when it isn't pinned. */
    pinnedAt: timestamp("pinned_at", { withTimezone: true }),
    ...madeBy,
  },
  (t) => [index("documents_project_idx").on(t.projectId), index("documents_updated_idx").on(t.updatedAt)],
);

/**
 * An artifact: something an agent made for Luke, such as a report or a web
 * page. It's a bundle of parts (a report, its data, a page...) with photos
 * inside them, and it keeps every version: an update adds a version rather
 * than overwriting. Luke reads and comments; he doesn't edit it.
 */
export const artifacts = pgTable(
  "artifacts",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    projectId: uuid("project_id").references(() => projects.id, { onDelete: "set null" }),
    title: text("title").notNull().default(""),
    /** The latest version's number. */
    version: integer("version").notNull().default(1),
    ...madeBy,
  },
  (t) => [index("artifacts_project_idx").on(t.projectId), index("artifacts_updated_idx").on(t.updatedAt)],
);

/** One version of an artifact. Versions are never changed once made. */
export const artifactVersions = pgTable(
  "artifact_versions",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    artifactId: uuid("artifact_id")
      .notNull()
      .references(() => artifacts.id, { onDelete: "cascade" }),
    number: integer("number").notNull(),
    /** What changed from the version before, e.g. "Charts now weekly, as Luke asked". */
    note: text("note"),
    createdByKind: text("created_by_kind").notNull().default("agent"),
    createdByName: text("created_by_name"),
    createdByRoutine: text("created_by_routine"),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [unique("artifact_versions_number_unique").on(t.artifactId, t.number)],
);

/** A part of one version: a Markdown document or an HTML page, shown as a tab when there are several. */
export const artifactParts = pgTable(
  "artifact_parts",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    versionId: uuid("version_id")
      .notNull()
      .references(() => artifactVersions.id, { onDelete: "cascade" }),
    position: integer("position").notNull(),
    name: text("name").notNull().default(""),
    format: text("format").notNull().default("markdown"), // "markdown" | "html"
    content: text("content").notNull().default(""),
  },
  (t) => [index("artifact_parts_version_idx").on(t.versionId)],
);

/**
 * A comment on a note, an artifact, a document, a task, a Work archive entry, a pipeline card or a whiteboard, by Luke or Claude. It can quote the
 * words it's about, on an artifact it records which version it was
 * made on, and on a whiteboard it can be pinned to a spot. Replies point at the comment they answer. Resolving closes it.
 */
export type CommentPin = { x: number; y: number; item?: string };

export const comments = pgTable(
  "comments",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    targetType: text("target_type").notNull(), // "note" | "artifact" | "document" | "task" | "entry" | "card" | "whiteboard"
    targetId: uuid("target_id").notNull(),
    parentId: uuid("parent_id").references((): AnyPgColumn => comments.id, { onDelete: "cascade" }),
    /** Artifacts only: the version number it was made on. */
    version: integer("version"),
    /** The words it's about, if Luke picked some. */
    quote: text("quote"),
    /** Whiteboards only: where it's pinned. With `item`, x and y are from that item's top left corner, so it moves with it. */
    pin: jsonb("pin").$type<CommentPin>(),
    body: text("body").notNull(),
    resolvedAt: timestamp("resolved_at", { withTimezone: true }),
    ...madeBy,
  },
  (t) => [index("comments_target_idx").on(t.targetType, t.targetId)],
);

/**
 * An @claude request: somewhere Luke wrote "@claude" (a note, a task, a
 * comment), so Claude knows what he asked, where and when, and whether it's
 * been dealt with. In a note the tag carries this row's id, so editing the
 * words around it doesn't make a new request; elsewhere it's matched by the
 * line it's on.
 */
export const mentions = pgTable(
  "mentions",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    targetType: text("target_type").notNull(), // "note" | "task" | "comment"
    targetId: uuid("target_id").notNull(),
    /** The line the tag is on: what Luke is asking. */
    context: text("context").notNull(),
    /** True when the tag in the text carries this row's id (notes). */
    anchored: boolean("anchored").notNull().default(false),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
    resolvedAt: timestamp("resolved_at", { withTimezone: true }),
    resolvedBy: text("resolved_by"), // e.g. "Claude", or null for Luke
    /** What Claude says it did. */
    reply: text("reply"),
    /** Set when a request that was already dealt with is taken out of the text; kept as history. */
    removedAt: timestamp("removed_at", { withTimezone: true }),
  },
  (t) => [index("mentions_target_idx").on(t.targetType, t.targetId)],
);

/**
 * A skill: written instructions telling Claude how Luke wants something done.
 * Only the title and description are shown to Claude up front; it reads the
 * body when a request matches, which keeps every call cheap. Skills used to be
 * called SOPs, so the table and its columns keep that name.
 */
export const skills = pgTable(
  "sops",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    title: text("title").notNull().default(""),
    /** What it covers and when to use it. Claude always sees this, so it stays short. */
    description: text("description").notNull().default(""),
    /** The full instructions, in Markdown. */
    body: text("body").notNull().default(""),
    ...madeBy,
  },
  (t) => [index("sops_title_idx").on(t.title)],
);

/**
 * A context file: background Claude should know, like who Luke is or who his
 * audience is. Like a skill, only the title and description are shown up front;
 * Claude reads the body when it's relevant to what it's doing.
 */
export const contextFiles = pgTable(
  "context_files",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    title: text("title").notNull().default(""),
    /** What it covers and when it's relevant. Claude always sees this, so it stays short. */
    description: text("description").notNull().default(""),
    /** The context itself, in Markdown. */
    body: text("body").notNull().default(""),
    ...madeBy,
  },
  (t) => [index("context_files_title_idx").on(t.title)],
);

/**
 * A routine: something Luke wants an agent to do on a schedule, like an end
 * of day recap. It lives here rather than in Claude, so any agent that checks
 * in (get_inbox) can see what's due and do it.
 */
export const routines = pgTable("routines", {
  id: uuid("id").primaryKey().defaultRandom(),
  title: text("title").notNull().default(""),
  /** What to do, in Markdown. */
  instructions: text("instructions").notNull().default(""),
  /** A skill to follow while doing it, if any. */
  skillId: uuid("sop_id"),
  frequency: text("frequency").notNull().default("daily"), // "check_in" | "daily" | "weekly" | "monthly"
  /** Time of day in Luke's time zone, "HH:MM". */
  time: text("time").notNull().default("20:00"),
  /** Weekly only: which days, 0 = Sunday ... 6 = Saturday. */
  days: integer("days").array().notNull().default([1, 2, 3, 4, 5]),
  /** Monthly only: the day of the month. Past the end of a short month, it runs on the last day. */
  dayOfMonth: integer("day_of_month").notNull().default(1),
  enabled: boolean("enabled").notNull().default(true),
  /** When the schedule last changed or it was turned on, so times before then aren't counted as due or missed. */
  scheduledFrom: timestamp("scheduled_from", { withTimezone: true }).notNull().defaultNow(),
  ...madeBy,
});

/** One time a routine was due: who picked it up, and how it went. One row per routine per due time. */
export const routineRuns = pgTable(
  "routine_runs",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    routineId: uuid("routine_id")
      .notNull()
      .references(() => routines.id, { onDelete: "cascade" }),
    /** The scheduled time this run is for. */
    dueAt: timestamp("due_at", { withTimezone: true }).notNull(),
    status: text("status").notNull(), // "running" | "done" | "failed" | "missed"
    agentName: text("agent_name"),
    startedAt: timestamp("started_at", { withTimezone: true }),
    finishedAt: timestamp("finished_at", { withTimezone: true }),
    /** What the agent says it did. */
    summary: text("summary"),
    /** What it made, if anything: a document (or, before documents, an artifact). */
    artifactId: uuid("artifact_id"),
    documentId: uuid("document_id"),
  },
  (t) => [unique("routine_runs_once").on(t.routineId, t.dueAt), index("routine_runs_due_idx").on(t.dueAt)],
);

/**
 * An entry in Luke's Work archive: a piece of work he's done, kept as raw
 * material for case studies, his portfolio and content. Anything from a quick
 * win to a multi-year project. The story is Markdown with photos in it; the
 * first photo is the cover.
 */
export const archiveEntries = pgTable(
  "archive_entries",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    title: text("title").notNull().default(""),
    size: text("size").notNull().default("win"), // "win" | "story" | "project"
    stage: text("stage").notNull().default("raw"), // "raw" | "drafted" | "published"
    story: text("story").notNull().default(""),
    company: text("company"),
    role: text("role"),
    /** When it happened, in Luke's words, e.g. "2021 to 2024" or "March 2025". */
    period: text("period"),
    /** The result, in a line. */
    outcome: text("outcome"),
    /** Names a client or has internal numbers, so it needs disguising before it's shared. */
    confidential: boolean("confidential").notNull().default(false),
    /**
     * Shown on Luke's portfolio site when he publishes it (never while
     * confidential). The fields below are what the site uses: the card's
     * title, button name, summary, kind and year, and the facts its AI may tell visitors.
     * The story itself never leaves LukeOS.
     */
    onPortfolio: boolean("on_portfolio").notNull().default(false),
    portfolioOrder: integer("portfolio_order").notNull().default(0),
    /** The card's title on the site, if not the entry's own. */
    portfolioTitle: text("portfolio_title"),
    portfolioShort: text("portfolio_short"),
    portfolioSummary: text("portfolio_summary"),
    portfolioKind: text("portfolio_kind"),
    portfolioYear: text("portfolio_year"),
    portfolioFacts: text("portfolio_facts").notNull().default(""),
    ...madeBy,
  },
  (t) => [index("archive_entries_updated_idx").on(t.updatedAt)],
);

/**
 * A question a visitor asked the AI on Luke's portfolio site, with the
 * answer it gave. The site sends these after answering, signed with the
 * portfolio key.
 */
export const visitorPrompts = pgTable(
  "visitor_prompts",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    /** "ask" (a question) or "fit" (a job description checked against Luke's work). */
    kind: text("kind").notNull().default("ask"),
    question: text("question").notNull(),
    reply: text("reply").notNull().default(""),
    /** The site's tab the visitor was on, e.g. "chat" or "evaluate". */
    tab: text("tab"),
    /** The site's look and reply style at the time, as JSON. */
    settings: text("settings"),
    /** Groups the questions from one visit. Random, so it says nothing about who they are. */
    visit: text("visit"),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("visitor_prompts_created_idx").on(t.createdAt)],
);

/**
 * A file (a PDF, a short video...) or a link (Figma, a live site, a video)
 * kept with a Work archive entry. Files are stored in the database, like
 * photos, and shown at /api/files/<id>.
 */
export const archiveFiles = pgTable(
  "archive_files",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    entryId: uuid("entry_id")
      .notNull()
      .references(() => archiveEntries.id, { onDelete: "cascade" }),
    kind: text("kind").notNull(), // "file" | "link"
    name: text("name").notNull().default(""),
    /** Links only. */
    url: text("url"),
    /** Files only. */
    mimeType: text("mime_type"),
    bytes: integer("bytes"),
    data: bytea("data"),
    createdByKind: madeBy.createdByKind,
    createdByName: madeBy.createdByName,
    createdByRoutine: madeBy.createdByRoutine,
    createdAt: madeBy.createdAt,
  },
  (t) => [index("archive_files_entry_idx").on(t.entryId)],
);

/**
 * A file kept in storage: Vercel Blob when it's set up (backend "blob"), or
 * the database otherwise ("db", bytes in `data`). Shown at /api/stored/<id>.
 * Used by Inspiration for its pictures and PDFs.
 */
export const storedFiles = pgTable("stored_files", {
  id: uuid("id").primaryKey().defaultRandom(),
  backend: text("backend").notNull(), // "blob" | "db"
  /** Blob only: where it lives, and whether the store is "private" or "public". */
  blobUrl: text("blob_url"),
  access: text("access"),
  mimeType: text("mime_type").notNull(),
  bytes: integer("bytes").notNull(),
  data: bytea("data"),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
});

/**
 * Something saved to Inspiration: a picture, a link (with its preview), a
 * video link, a quote or a PDF. Shown in a gallery and tagged by Claude.
 */
export const inspirationItems = pgTable(
  "inspiration_items",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    kind: text("kind").notNull(), // "image" | "link" | "video" | "text" | "file"
    title: text("title").notNull().default(""),
    /** Links and videos: the address. Pictures: where it came from, if known. */
    url: text("url"),
    /** Quotes and text snippets. */
    body: text("body").notNull().default(""),
    /** Luke's own note about it. */
    note: text("note").notNull().default(""),
    /** Claude's short description, so search finds it by what's in it. */
    summary: text("summary"),
    tags: text("tags").array().notNull().default(sql`'{}'::text[]`),
    projectId: uuid("project_id").references(() => projects.id, { onDelete: "set null" }),
    /** The picture (about 2000px) and its small copy for the gallery. */
    imageId: uuid("image_id").references(() => storedFiles.id, { onDelete: "set null" }),
    thumbId: uuid("thumb_id").references(() => storedFiles.id, { onDelete: "set null" }),
    width: integer("width"),
    height: integer("height"),
    /** PDFs and other files. */
    fileId: uuid("file_id").references(() => storedFiles.id, { onDelete: "set null" }),
    fileName: text("file_name"),
    /** When Claude last tagged and described it. Empty means it's waiting for the next check-in. */
    taggedAt: timestamp("tagged_at", { withTimezone: true }),
    ...madeBy,
  },
  (t) => [index("inspiration_items_created_idx").on(t.createdAt), index("inspiration_items_project_idx").on(t.projectId)],
);

/** A photo pasted into a note, kept in the database and shown at /api/images/<id>. */
export const images = pgTable("images", {
  id: uuid("id").primaryKey().defaultRandom(),
  mimeType: text("mime_type").notNull(),
  bytes: integer("bytes").notNull(),
  data: bytea("data").notNull(),
  ...madeBy,
});

/** Small app-wide settings, such as Luke's time zone (so "today" is his today). */
export const appSettings = pgTable("app_settings", {
  key: text("key").primaryKey(),
  value: text("value").notNull(),
});

/**
 * An app that registered itself to connect to LukeOS (Claude on the web,
 * Claude Code...). Registering alone grants nothing: Luke still has to
 * approve a connection while signed in.
 */
export const oauthClients = pgTable("oauth_clients", {
  id: text("id").primaryKey(), // client_id
  name: text("name").notNull(),
  redirectUris: text("redirect_uris").notNull(), // JSON array
  secretHash: text("secret_hash"), // only for clients that asked for a secret
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
});

/** One-time codes handed back to Claude after Luke approves, valid for a few minutes. */
export const oauthCodes = pgTable("oauth_codes", {
  id: text("id").primaryKey(), // sha256(code), hex
  clientId: text("client_id").notNull(),
  redirectUri: text("redirect_uri").notNull(),
  codeChallenge: text("code_challenge").notNull(),
  expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
});

/**
 * A Claude connection Luke approved: Claude's own key into LukeOS. Luke can
 * disconnect it from Settings, which stops it working straight away.
 */
export const agentConnections = pgTable("agent_connections", {
  id: uuid("id").primaryKey().defaultRandom(),
  clientId: text("client_id").notNull(),
  name: text("name").notNull(), // e.g. "Claude" or "Claude Code"
  refreshTokenHash: text("refresh_token_hash").notNull().unique(),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  lastUsedAt: timestamp("last_used_at", { withTimezone: true }),
  revokedAt: timestamp("revoked_at", { withTimezone: true }),
});

/** Short-lived keys Claude sends with each request, renewed with the connection's refresh token. */
export const agentAccessTokens = pgTable(
  "agent_access_tokens",
  {
    id: text("id").primaryKey(), // sha256(token), hex
    connectionId: uuid("connection_id")
      .notNull()
      .references(() => agentConnections.id, { onDelete: "cascade" }),
    expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
  },
  (t) => [index("agent_access_tokens_connection_idx").on(t.connectionId)],
);

/**
 * A short line for each change Claude made through the connector ("Added task
 * "Call Mum""), shown as the activity log in the Agents section.
 */
export const activityLog = pgTable(
  "activity_log",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    at: timestamp("at", { withTimezone: true }).notNull().defaultNow(),
    agentName: text("agent_name").notNull(), // e.g. "Claude"
    routine: text("routine"),
    tool: text("tool").notNull(),
    summary: text("summary").notNull(),
    itemType: text("item_type"), // "task" | "note" | "artifact" | "project" | "sop" (a skill) | "routine" | "entry" | "inspiration" | "context" | "document" | "card", when it's about one thing
    itemId: uuid("item_id"),
  },
  (t) => [index("activity_log_at_idx").on(t.at)],
);

export type MessageAttachmentRow = {
  fileId: string;
  /** Photos: a small copy for the chain. */
  thumbId?: string | null;
  kind: "image" | "video" | "file";
  name: string;
  mimeType: string;
  bytes: number;
  width?: number | null;
  height?: number | null;
};

/**
 * One text in the Messages chain between Luke and Claude. Luke's messages
 * wait until Claude answers them at a check-in; Claude's messages are unread
 * until Luke opens Messages.
 */
export const messages = pgTable(
  "messages",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    body: text("body").notNull(),
    /** Something in LukeOS the message is about, shown as a card under it. */
    linkType: text("link_type"), // "task" | "note" | "artifact" | "project" | "routine" | "entry" | "document"
    linkId: uuid("link_id"),
    /** Photos, videos and files sent with it, kept in stored_files. */
    attachments: jsonb("attachments").$type<MessageAttachmentRow[]>().notNull().default([]),
    /** Claude's messages: when Luke saw it. */
    readAt: timestamp("read_at", { withTimezone: true }),
    /** Luke's messages: when Claude dealt with it, and the reply that did. */
    answeredAt: timestamp("answered_at", { withTimezone: true }),
    answeredBy: uuid("answered_by"),
    /** The message this one replies to (either side's). Kept even if that one is unsent or gone. */
    replyTo: uuid("reply_to"),
    /** When the sender last changed the text. */
    editedAt: timestamp("edited_at", { withTimezone: true }),
    /** Unsent: the chain shows a quiet line in its place, and it waits in Trash. */
    deletedAt: timestamp("deleted_at", { withTimezone: true }),
    createdByKind: text("created_by_kind").notNull().default("user"), // "user" | "agent"
    createdByName: text("created_by_name"),
    createdByRoutine: text("created_by_routine"),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("messages_created_idx").on(t.createdAt)],
);

/** A browser or phone that has said yes to notifications. */
export const pushSubscriptions = pgTable("push_subscriptions", {
  id: uuid("id").primaryKey().defaultRandom(),
  endpoint: text("endpoint").notNull().unique(),
  p256dh: text("p256dh").notNull(),
  auth: text("auth").notNull(),
  deviceName: text("device_name").notNull(),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  lastSentAt: timestamp("last_sent_at", { withTimezone: true }),
});

/**
 * An iPhone with the LukeOS app that said yes to notifications. Apple gives each
 * install a token to send to; "sandbox" is an app put on the phone from Xcode,
 * "production" one that came through TestFlight.
 */
export const apnsDevices = pgTable("apns_devices", {
  id: uuid("id").primaryKey().defaultRandom(),
  token: text("token").notNull().unique(),
  deviceName: text("device_name").notNull(),
  environment: text("environment").notNull().default("sandbox"),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  lastSentAt: timestamp("last_sent_at", { withTimezone: true }),
});

/**
 * Time Luke spent focusing: a finished pomodoro, or the regular timer when he
 * stops it. The timers themselves run on his device; only the results are kept.
 */
export const focusSessions = pgTable(
  "focus_sessions",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    kind: text("kind").notNull(), // "pomodoro" | "timer"
    /** What it was for, if anyone said. */
    label: text("label"),
    startedAt: timestamp("started_at", { withTimezone: true }).notNull(),
    endedAt: timestamp("ended_at", { withTimezone: true }).notNull(),
    /** Time actually focused, leaving out pauses. */
    seconds: integer("seconds").notNull(),
    createdByKind: text("created_by_kind").notNull().default("user"), // "user" | "agent"
    createdByName: text("created_by_name"),
    createdByRoutine: text("created_by_routine"),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("focus_sessions_ended_idx").on(t.endedAt)],
);

/** A saved web link on a project's Links tab: an address, a title and an optional note. */
export const projectLinks = pgTable(
  "project_links",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    projectId: uuid("project_id")
      .notNull()
      .references(() => projects.id, { onDelete: "cascade" }),
    url: text("url").notNull(),
    title: text("title"),
    note: text("note"),
    // Set while pinned to the top of the list; newest pin first.
    pinnedAt: timestamp("pinned_at", { withTimezone: true }),
    createdByKind: madeBy.createdByKind,
    createdByName: madeBy.createdByName,
    createdByRoutine: madeBy.createdByRoutine,
    createdAt: madeBy.createdAt,
    updatedAt: madeBy.updatedAt,
  },
  (t) => [index("project_links_project_idx").on(t.projectId)],
);

/**
 * A whiteboard: frames, text, stickies, shapes and arrows, kept as one compact
 * JSON tree (see src/lib/whiteboard.ts). `version` goes up with every save, so
 * the screen can tell when Claude has changed the board while it's open.
 */
export const whiteboards = pgTable(
  "whiteboards",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    title: text("title").notNull().default(""),
    projectId: uuid("project_id").references(() => projects.id, { onDelete: "set null" }),
    items: jsonb("items").$type<WhiteboardItem[]>().notNull().default([]),
    version: integer("version").notNull().default(1),
    ...madeBy,
  },
  (t) => [index("whiteboards_updated_idx").on(t.updatedAt)],
);

/**
 * Something to listen to in Listen. Either an MP3 Luke uploaded (kept in
 * storage, `fileId`), or a podcast episode he picked, played straight from
 * the podcast's own servers (`audioUrl`), so it takes no storage. Deleting
 * one deletes it for good (no Trash), so its file's space comes back at once.
 */
export const listenEpisodes = pgTable(
  "listen_episodes",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    kind: text("kind").notNull(), // "upload" | "podcast"
    title: text("title").notNull().default(""),
    /** The podcast's name, or an uploaded song's artist. */
    show: text("show"),
    /** Podcasts: the episode's audio on the podcast's servers. */
    audioUrl: text("audio_url"),
    /** Uploads: the kept file. */
    fileId: uuid("file_id").references(() => storedFiles.id, { onDelete: "set null" }),
    fileName: text("file_name"),
    bytes: integer("bytes"),
    artworkUrl: text("artwork_url"),
    description: text("description").notNull().default(""),
    /** Podcasts: where it came from, so it's never added twice. */
    feedUrl: text("feed_url"),
    guid: text("guid"),
    publishedAt: timestamp("published_at", { withTimezone: true }),
    durationSeconds: integer("duration_seconds"),
    /** How far Luke got. */
    positionSeconds: integer("position_seconds").notNull().default(0),
    lastPlayedAt: timestamp("last_played_at", { withTimezone: true }),
    finishedAt: timestamp("finished_at", { withTimezone: true }),
    /** Luke answered "Keep" when asked whether to delete it after finishing. */
    kept: boolean("kept").notNull().default(false),
    createdByKind: text("created_by_kind").notNull().default("user"), // "user" | "agent"
    createdByName: text("created_by_name"),
    createdByRoutine: text("created_by_routine"),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
    updatedAt: timestamp("updated_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("listen_episodes_created_idx").on(t.createdAt)],
);

/** A playlist in Listen: episodes and songs in Luke's order. */
export const listenPlaylists = pgTable("listen_playlists", {
  id: uuid("id").primaryKey().defaultRandom(),
  title: text("title").notNull().default(""),
  /** An emoji Luke picked (older rows may hold a PLAYLIST_ICONS name). Empty shows the first item's artwork. */
  icon: text("icon"),
  createdByKind: text("created_by_kind").notNull().default("user"),
  createdByName: text("created_by_name"),
  createdByRoutine: text("created_by_routine"),
  createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  updatedAt: timestamp("updated_at", { withTimezone: true }).notNull().defaultNow(),
});

export const listenPlaylistItems = pgTable(
  "listen_playlist_items",
  {
    playlistId: uuid("playlist_id")
      .notNull()
      .references(() => listenPlaylists.id, { onDelete: "cascade" }),
    episodeId: uuid("episode_id")
      .notNull()
      .references(() => listenEpisodes.id, { onDelete: "cascade" }),
    position: integer("position").notNull(),
  },
  (t) => [primaryKey({ columns: [t.playlistId, t.episodeId] })],
);

/**
 * One day of Luke's Fitbit numbers (from the Google Health API), in his time zone.
 * `summary` is what the Health page and Claude read; `raw` keeps Google's own data points
 * for that day, so a new number can be shown later without fetching again.
 */
export const healthDays = pgTable("health_days", {
  date: date("date", { mode: "string" }).primaryKey(),
  summary: jsonb("summary").$type<import("@/lib/health").HealthSummary>().notNull(),
  raw: jsonb("raw").$type<Record<string, unknown[]>>().notNull().default({}),
  updatedAt: timestamp("updated_at", { withTimezone: true }).notNull().defaultNow(),
});

/**
 * Someone Luke follows in his X feed. Claude checks their profile on X in
 * Luke's own browser a few times a day and saves their new posts.
 */
export const xPeople = pgTable(
  "x_people",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    /** Their X username, without the @. */
    handle: text("handle").notNull(),
    name: text("name"),
    /** Where they work, shown next to their name. */
    company: text("company"),
    avatarUrl: text("avatar_url"),
    /** When Claude last looked at their profile. */
    checkedAt: timestamp("checked_at", { withTimezone: true }),
    /** Whether Luke follows them on X, as last seen there (null: not known yet). */
    following: boolean("following"),
    /** Luke asked to follow (true) or unfollow (false) them on X; Claude does it at the next check-in. */
    followWant: boolean("follow_want"),
    /** Why the last try to follow or unfollow didn't work. */
    followError: text("follow_error"),
    createdByKind: madeBy.createdByKind,
    createdByName: madeBy.createdByName,
    createdByRoutine: madeBy.createdByRoutine,
    createdAt: madeBy.createdAt,
    updatedAt: madeBy.updatedAt,
  },
  (t) => [uniqueIndex("x_people_handle_idx").on(sql`lower(${t.handle})`)],
);

/** A post on X by someone Luke follows, as Claude read it from X. */
export const xPosts = pgTable(
  "x_posts",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    personId: uuid("person_id")
      .notNull()
      .references(() => xPeople.id, { onDelete: "cascade" }),
    /** X's own id for the post (the number in its address), so it's never saved twice. */
    xId: text("x_id").notNull().unique(),
    url: text("url").notNull(),
    text: text("text").notNull().default(""),
    /** "post", "quote" (quoting someone else's post) or "reply" (to someone else). */
    kind: text("kind").notNull().default("post"),
    /** The post it quotes or replies to, when there is one. */
    context: jsonb("context").$type<{ author: string | null; text: string | null; url: string | null; media?: string[] }>(),
    /** Picture addresses on X's servers. */
    media: jsonb("media").$type<string[]>().notNull().default([]),
    postedAt: timestamp("posted_at", { withTimezone: true }).notNull(),
    /** When Luke swiped it off his catch-up pile on the phone. Null: still in the pile. */
    caughtUpAt: timestamp("caught_up_at", { withTimezone: true }),
    createdByKind: madeBy.createdByKind,
    createdByName: madeBy.createdByName,
    createdByRoutine: madeBy.createdByRoutine,
    createdAt: madeBy.createdAt,
  },
  (t) => [index("x_posts_posted_idx").on(t.postedAt), index("x_posts_person_idx").on(t.personId)],
);

/**
 * A reply Luke wrote to a post in his X feed. "queued" waits for Claude to
 * post it on X exactly as written; "draft" is one Claude wrote, which never
 * goes out until Luke sends it himself.
 */
export const xReplies = pgTable(
  "x_replies",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    postId: uuid("post_id")
      .notNull()
      .references(() => xPosts.id, { onDelete: "cascade" }),
    text: text("text").notNull(),
    /** "reply": a reply under the post. "quote": a quote post of it (Luke's own post with theirs embedded). */
    kind: text("kind").notNull().default("reply"),
    status: text("status").notNull().default("queued"), // "draft" | "queued" | "sent" | "failed"
    /** Why it couldn't be posted. */
    error: text("error"),
    /** The reply's own address on X, once posted. */
    replyUrl: text("reply_url"),
    sentAt: timestamp("sent_at", { withTimezone: true }),
    createdByKind: madeBy.createdByKind,
    createdByName: madeBy.createdByName,
    createdByRoutine: madeBy.createdByRoutine,
    createdAt: madeBy.createdAt,
    updatedAt: madeBy.updatedAt,
  },
  (t) => [index("x_replies_post_idx").on(t.postId), index("x_replies_status_idx").on(t.status)],
);

/**
 * Something someone in Luke's X feed did with Luke himself (replied to him,
 * mentioned him, liked his post, messaged him), read from his X notifications
 * and messages. Shows who is engaging with him, so he can keep it going.
 */
export const xEngagements = pgTable(
  "x_engagements",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    personId: uuid("person_id")
      .notNull()
      .references(() => xPeople.id, { onDelete: "cascade" }),
    /** "reply", "mention", "like" or "dm". */
    kind: text("kind").notNull().default("reply"),
    /** Unique per engagement, so it's never saved twice: their reply's id, or e.g. "like:<post id>:<handle>". */
    key: text("key").notNull().unique(),
    /** Their reply or mention on X, or the post of Luke's they liked. */
    url: text("url"),
    text: text("text").notNull().default(""),
    at: timestamp("at", { withTimezone: true }).notNull(),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("x_engagements_person_idx").on(t.personId, t.at)],
);

/** Luke's likes, reposts and bookmarks on X feed posts. Claude does them on X at the next check-in. */
export const xActions = pgTable(
  "x_actions",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    postId: uuid("post_id")
      .notNull()
      .references(() => xPosts.id, { onDelete: "cascade" }),
    /** "like", "repost" or "bookmark". */
    kind: text("kind").notNull(),
    /** What Luke wants: on (liked) or off. */
    want: boolean("want").notNull().default(true),
    /** What it is on X right now, as far as LukeOS knows. */
    done: boolean("done").notNull().default(false),
    /** Why the last try didn't work. */
    error: text("error"),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
    updatedAt: timestamp("updated_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [uniqueIndex("x_actions_post_kind_idx").on(t.postId, t.kind)],
);

/** A thumbnail idea for a content package: the words on it and how dark it is. */
export type PackageThumbnail = { id: string; text: string; tone: "dark" | "mid" | "light"; locked: boolean; by: "user" | "agent"; addedAt: string };
/** A title idea for a content package. */
export type PackageTitle = { id: string; text: string; locked: boolean; by: "user" | "agent"; addedAt: string };
/** An outline for a content package: its angle, one line pitch, the beats in order and the formats it suits. */
export type PackageOutline = {
  id: string;
  angle: string;
  pitch: string;
  beats: string[];
  fits: string[];
  locked: boolean;
  by: "user" | "agent";
  addedAt: string;
};
/** A draft written from one of the package's outlines (or from nothing), in Markdown. */
export type PackageDraft = { id: string; outlineId: string | null; name: string; body: string; by: "user" | "agent"; updatedAt: string };
/** One format of the package (an X thread, a LinkedIn post...), made from the draft. */
export type PackageFormat = { text: string; status: "draft" | "ready"; postOn: string | null; by: "user" | "agent"; updatedAt: string };

/**
 * A content package: one idea Luke is making into posts and videos, in the
 * Content section. It holds its packaging (thumbnails, titles, outlines, each
 * of which he can lock so it stays), its drafts and its formats. It replaced
 * the old Content project pipeline (its cards were copied in, 2026-11-28).
 */
export const contentPackages = pgTable(
  "content_packages",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    title: text("title").notNull(),
    notes: text("notes"),
    /** "idea" (a fresh idea waiting for Luke to save or turn down), "saved" (in his Packages), "ready" or "posted". */
    stage: text("stage").notNull().default("saved"),
    /** Where the idea came from, e.g. "From Radar", "From Luke's notes". */
    source: text("source"),
    /** Why it's worth making, in a line. */
    why: text("why"),
    thumbnails: jsonb("thumbnails").$type<PackageThumbnail[]>().notNull().default([]),
    thumbnailPick: text("thumbnail_pick"),
    titles: jsonb("titles").$type<PackageTitle[]>().notNull().default([]),
    outlines: jsonb("outlines").$type<PackageOutline[]>().notNull().default([]),
    drafts: jsonb("drafts").$type<PackageDraft[]>().notNull().default([]),
    formats: jsonb("formats").$type<Record<string, PackageFormat>>().notNull().default({}),
    /** The formats shown on its Formats step. */
    shownFormats: jsonb("shown_formats").$type<string[]>().notNull().default(["x_thread", "linkedin", "short"]),
    /** When Luke last opened it, so what Claude added since shows as New. */
    seenAt: timestamp("seen_at", { withTimezone: true }),
    /** Set when Luke turns down a fresh idea: hidden, but kept so Claude never suggests it again. */
    rejectedAt: timestamp("rejected_at", { withTimezone: true }),
    rejectReason: text("reject_reason"),
    /** The old Content pipeline card it was copied from. */
    fromCardId: uuid("from_card_id"),
    ...madeBy,
  },
  (t) => [index("content_packages_stage_idx").on(t.stage)],
);

/**
 * Something Luke asked Claude to do in the Content section (more titles, write a
 * draft, change a format...). LukeOS has no AI of its own: it waits here until
 * Claude checks in (get_inbox), does it, and answers it.
 */
export const contentRequests = pgTable(
  "content_requests",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    packageId: uuid("package_id").references(() => contentPackages.id, { onDelete: "cascade" }),
    /** "ideas", "package", "thumbnails", "titles", "outlines", "draft", "format" or "radar". */
    about: text("about").notNull(),
    /** Which draft or format it's about (a draft id, or a format key like "x_thread"). */
    target: text("target"),
    /** What Luke asked, in his words. Empty for a plain "more, please". */
    text: text("text").notNull().default(""),
    status: text("status").notNull().default("open"), // "open" | "done"
    reply: text("reply"),
    doneAt: timestamp("done_at", { withTimezone: true }),
    createdAt: timestamp("created_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("content_requests_status_idx").on(t.status), index("content_requests_package_idx").on(t.packageId)],
);

/** A timely story on the Content section's Radar, found and written up by Claude. */
export const radarStories = pgTable(
  "radar_stories",
  {
    id: uuid("id").primaryKey().defaultRandom(),
    category: text("category").notNull().default(""),
    headline: text("headline").notNull(),
    /** What happened, in a few short paragraphs (blank lines between). */
    summary: text("summary").notNull().default(""),
    /** Why it matters to Luke's audience. */
    why: text("why").notNull().default(""),
    links: jsonb("links").$type<{ title: string; url: string; site?: string }[]>().notNull().default([]),
    /** When the story broke. */
    storyAt: timestamp("story_at", { withTimezone: true }).notNull().defaultNow(),
    /** Luke said "Not for me". */
    dismissedAt: timestamp("dismissed_at", { withTimezone: true }),
    /** The package Luke made from it. */
    packageId: uuid("package_id").references(() => contentPackages.id, { onDelete: "set null" }),
    createdByKind: madeBy.createdByKind,
    createdByName: madeBy.createdByName,
    createdByRoutine: madeBy.createdByRoutine,
    createdAt: madeBy.createdAt,
  },
  (t) => [uniqueIndex("radar_stories_headline_idx").on(sql`lower(${t.headline})`), index("radar_stories_at_idx").on(t.storyAt)],
);
