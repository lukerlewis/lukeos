import "server-only";
import { randomUUID } from "node:crypto";
import { and, asc, desc, eq, inArray, isNotNull, isNull, sql } from "drizzle-orm";
import { z } from "zod";
import { db, schema } from "@/db";
import type { PackageDraft, PackageFormat, PackageOutline, PackageThumbnail, PackageTitle } from "@/db/schema";
import { defineOperation, madeByColumns, madeByOf, OperationError, type Actor, type MadeBy } from "./define";
import { sendPush } from "./push";

const { contentPackages, contentRequests, radarStories } = schema;

/** The formats a package can be shaped into, in the order they're shown. */
export const FORMATS = [
  { key: "x_thread", name: "X thread" },
  { key: "linkedin", name: "LinkedIn post" },
  { key: "short", name: "Short video" },
  { key: "youtube", name: "YouTube video" },
  { key: "substack", name: "Substack" },
] as const;
export type FormatKey = (typeof FORMATS)[number]["key"];
const formatKeys = FORMATS.map((f) => f.key) as [FormatKey, ...FormatKey[]];
export const formatName = (key: string) => FORMATS.find((f) => f.key === key)?.name ?? key;

export const stages = ["idea", "saved", "ready", "posted"] as const;
export type Stage = (typeof stages)[number];

export const askAbouts = ["ideas", "package", "thumbnails", "titles", "outlines", "draft", "format", "radar"] as const;
export type AskAbout = (typeof askAbouts)[number];

export type ContentAsk = {
  id: string;
  packageId: string | null;
  about: AskAbout;
  target: string | null;
  text: string;
  status: "open" | "done";
  reply: string | null;
  createdAt: Date;
  doneAt: Date | null;
};

/** Where a package is: three steps, each done or not, and what to do next. */
export type PackageProgress = { packaging: boolean; draft: boolean; formats: boolean; next: string };

export type PackageSummary = {
  id: string;
  title: string;
  stage: Stage;
  source: string | null;
  why: string | null;
  thumbnail: { text: string; tone: PackageThumbnail["tone"] } | null;
  progress: PackageProgress;
  /** Claude added something since Luke last opened it. */
  isNew: boolean;
  /** Luke asked Claude for something on it that isn't done yet. */
  waiting: number;
  madeBy: MadeBy;
  createdAt: Date;
  updatedAt: Date;
};

export type Package = Omit<PackageSummary, "thumbnail" | "isNew" | "waiting"> & {
  notes: string | null;
  thumbnailId: string | null;
  thumbnails: (PackageThumbnail & { isNew: boolean })[];
  titles: (PackageTitle & { isNew: boolean })[];
  outlines: (PackageOutline & { isNew: boolean })[];
  drafts: (PackageDraft & { isNew: boolean })[];
  formats: {
    key: FormatKey;
    name: string;
    shown: boolean;
    text: string;
    status: "draft" | "ready";
    postOn: string | null;
    by: "user" | "agent" | null;
    updatedAt: string | null;
  }[];
  asks: ContentAsk[];
  seenAt: Date | null;
};

export type RadarStory = {
  id: string;
  category: string;
  headline: string;
  summary: string;
  why: string;
  links: { title: string; url: string; site?: string }[];
  storyAt: Date;
  packageId: string | null;
  madeBy: MadeBy;
};

type Row = typeof contentPackages.$inferSelect;

const shortId = () => randomUUID().replace(/-/g, "").slice(0, 10);
const by = (actor: Actor) => (actor.kind === "agent" ? "agent" : "user") as "user" | "agent";
const live = and(isNull(contentPackages.deletedAt), isNull(contentPackages.rejectedAt));

/** What get_inbox tells Claude about doing Luke's Content asks. */
export const CONTENT_HOW_TO =
  'Do each ask, then answer_content_ask with a short reply. get_package shows the package. "ideas": add 6 fresh ideas with create_package (they start as fresh ideas), following the Content ideas skill, after checking get_content_turned_down. "package": thumbnails, titles and outlines for it (add_package_ideas), following the Content packaging skill. "thumbnails", "titles", "outlines": more of that kind with add_package_ideas and replaceUnlocked: true (locked ones stay). "draft": target is an outline id (write a new draft from it with save_draft and outlineId) or a draft id (change that draft as asked). "format": target is the format key; write or change it with update_format from the package\'s draft. "radar": find timely stories for Luke\'s audience and save_radar_stories. Luke\'s words (text) say how he wants it.';

// ---------- Reading ----------

function progressOf(p: Row): PackageProgress {
  const packaging = p.outlines.length > 0 || p.titles.length > 0 || p.thumbnails.length > 0;
  const draft = p.drafts.some((d) => d.body.replace(/^#+ .*$/gm, "").trim());
  const formats = Object.values(p.formats).some((f) => f.text.trim());
  const next =
    p.stage === "posted" ? "Posted" : p.stage === "ready" ? "Ready to post" : !packaging ? "Package it" : !draft ? "Start a draft" : !formats ? "Formats" : "Mark ready";
  return { packaging, draft, formats, next };
}

function newSince(p: Row) {
  const seen = p.seenAt?.getTime() ?? 0;
  return (o: { by: string; addedAt?: string; updatedAt?: string }) => o.by === "agent" && Date.parse(o.addedAt ?? o.updatedAt ?? "") > seen;
}

function pickedThumbnail(p: Row) {
  if (!p.thumbnails.length) return null;
  return p.thumbnails.find((x) => x.id === p.thumbnailPick) ?? p.thumbnails[0];
}

function summarize(p: Row, waiting: number): PackageSummary {
  const t = pickedThumbnail(p);
  return {
    id: p.id,
    title: p.title,
    stage: (stages as readonly string[]).includes(p.stage) ? (p.stage as Stage) : "saved",
    source: p.source,
    why: p.why,
    thumbnail: t && { text: t.text, tone: t.tone },
    progress: progressOf(p),
    isNew: [...p.thumbnails, ...p.titles, ...p.outlines, ...p.drafts].some(newSince(p)),
    waiting,
    madeBy: madeByOf(p),
    createdAt: p.createdAt,
    updatedAt: p.updatedAt,
  };
}

async function openAskCounts(ids: string[]) {
  if (!ids.length) return new Map<string, number>();
  const rows = await db
    .select({ packageId: contentRequests.packageId, n: sql<number>`count(*)`.mapWith(Number) })
    .from(contentRequests)
    .where(and(inArray(contentRequests.packageId, ids), eq(contentRequests.status, "open")))
    .groupBy(contentRequests.packageId);
  return new Map(rows.map((r) => [r.packageId!, r.n]));
}

const toAsk = (r: typeof contentRequests.$inferSelect): ContentAsk => ({
  id: r.id,
  packageId: r.packageId,
  about: r.about as AskAbout,
  target: r.target,
  text: r.text,
  status: r.status === "done" ? "done" : "open",
  reply: r.reply,
  createdAt: r.createdAt,
  doneAt: r.doneAt,
});

const toStory = (r: typeof radarStories.$inferSelect): RadarStory => ({
  id: r.id,
  category: r.category,
  headline: r.headline,
  summary: r.summary,
  why: r.why,
  links: r.links,
  storyAt: r.storyAt,
  packageId: r.packageId,
  madeBy: madeByOf(r),
});

export async function listAsks(filter: { open?: boolean; packageId?: string; limit?: number } = {}) {
  const where = [filter.open ? eq(contentRequests.status, "open") : undefined, filter.packageId ? eq(contentRequests.packageId, filter.packageId) : undefined];
  const rows = await db
    .select()
    .from(contentRequests)
    .where(and(...where))
    .orderBy(filter.open ? asc(contentRequests.createdAt) : desc(contentRequests.createdAt))
    .limit(filter.limit ?? 100);
  return rows.map(toAsk);
}

/** Radar stories from the last two weeks Luke hasn't turned down, newest first. */
export async function listRadar(limit = 60): Promise<RadarStory[]> {
  const rows = await db
    .select()
    .from(radarStories)
    .where(and(isNull(radarStories.dismissedAt), sql`${radarStories.storyAt} > now() - interval '14 days'`))
    .orderBy(desc(radarStories.storyAt))
    .limit(limit);
  return rows.map(toStory);
}

/** Fresh ideas Luke turned down, newest first: never suggest these again. */
export async function listTurnedDown(limit = 300) {
  return db
    .select({ title: contentPackages.title, reason: contentPackages.rejectReason })
    .from(contentPackages)
    .where(and(isNotNull(contentPackages.rejectedAt), isNull(contentPackages.deletedAt)))
    .orderBy(desc(contentPackages.rejectedAt))
    .limit(limit)
    .then((rows) => rows.map(({ title, reason }) => (reason ? { title, reason } : { title })));
}

/** Everything the Content section shows: packages, fresh ideas, Radar and what's waiting on Claude. */
export async function getContent(filter: { search?: string } = {}) {
  const q = filter.search?.trim();
  const rows = await db
    .select()
    .from(contentPackages)
    .where(and(live, q ? sql`(${contentPackages.title} ilike ${`%${q.replace(/[\\%_]/g, "\\$&")}%`} or coalesce(${contentPackages.notes}, '') ilike ${`%${q.replace(/[\\%_]/g, "\\$&")}%`})` : undefined))
    .orderBy(desc(contentPackages.updatedAt))
    .limit(500);
  const [waiting, radar, asks] = await Promise.all([openAskCounts(rows.map((r) => r.id)), listRadar(), listAsks({ open: true })]);
  const all = rows.map((r) => summarize(r, waiting.get(r.id) ?? 0));
  return {
    now: Date.now(),
    packages: all.filter((p) => p.stage !== "idea"),
    ideas: all.filter((p) => p.stage === "idea").sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime()),
    radar,
    asks,
  };
}

async function row(id: string) {
  const [r] = await db
    .select()
    .from(contentPackages)
    .where(and(eq(contentPackages.id, id), isNull(contentPackages.deletedAt)))
    .limit(1);
  if (!r) throw new OperationError("That package doesn't exist, or it was deleted.", 404);
  return r;
}

export async function getPackage(id: string): Promise<Package> {
  const [p, asks] = await Promise.all([row(id), listAsks({ packageId: id, limit: 50 })]);
  const isNew = newSince(p);
  const s = summarize(p, 0);
  return {
    id: s.id,
    title: s.title,
    stage: s.stage,
    source: s.source,
    why: s.why,
    progress: s.progress,
    madeBy: s.madeBy,
    createdAt: s.createdAt,
    updatedAt: s.updatedAt,
    notes: p.notes,
    thumbnailId: pickedThumbnail(p)?.id ?? null,
    thumbnails: p.thumbnails.map((t) => ({ ...t, isNew: isNew(t) })),
    titles: p.titles.map((t) => ({ ...t, isNew: isNew(t) })),
    outlines: p.outlines.map((o) => ({ ...o, isNew: isNew(o) })),
    drafts: p.drafts.map((d) => ({ ...d, isNew: isNew(d) })),
    formats: FORMATS.map((f) => {
      const x = p.formats[f.key];
      return {
        key: f.key,
        name: f.name,
        shown: p.shownFormats.includes(f.key),
        text: x?.text ?? "",
        status: x?.status ?? "draft",
        postOn: x?.postOn ?? null,
        by: x?.by ?? null,
        updatedAt: x?.updatedAt ?? null,
      };
    }),
    asks,
    seenAt: p.seenAt,
  };
}

// ---------- Writing ----------

/** Reads a package, lets `change` edit it, saves it and returns it. */
async function edit(id: string, change: (p: Row) => Partial<Row> | void) {
  const p = await row(id);
  const patch = change(p) ?? {};
  await db
    .update(contentPackages)
    .set({ ...patch, updatedAt: new Date() })
    .where(eq(contentPackages.id, id));
  return getPackage(id);
}

type OptionKind = "thumbnails" | "titles" | "outlines";

function findOption(p: Row, kind: OptionKind, id: string) {
  const i = (p[kind] as { id: string }[]).findIndex((o) => o.id === id);
  if (i < 0) throw new OperationError(`There's no ${kind.slice(0, -1)} with id "${id}" on this package.`, 404);
  return i;
}

async function createPackage(input: { title: string; notes?: string; source?: string; why?: string; stage?: Stage }, actor: Actor) {
  const [r] = await db
    .insert(contentPackages)
    .values({
      title: input.title,
      notes: input.notes?.trim() || null,
      source: input.source?.trim() || null,
      why: input.why?.trim() || null,
      stage: input.stage ?? (actor.kind === "agent" ? "idea" : "saved"),
      seenAt: new Date(),
      ...madeByColumns(actor),
    })
    .returning({ id: contentPackages.id });
  return r.id;
}

async function ask(input: { packageId?: string; about: AskAbout; target?: string; text?: string }) {
  if (input.packageId) await row(input.packageId);
  const [r] = await db
    .insert(contentRequests)
    .values({ packageId: input.packageId ?? null, about: input.about, target: input.target ?? null, text: input.text?.trim() ?? "" })
    .returning();
  return toAsk(r);
}

// ---------- Inputs ----------

const packageId = z.uuid().describe("The package's id.");
const kind = z.enum(["thumbnails", "titles", "outlines"]).describe('"thumbnails", "titles" or "outlines".');
const tone = z.enum(["dark", "mid", "light"]).describe("How the thumbnail looks: dark (white words on black), mid (grey) or light (black words on white).");
const thumbnailIn = z.object({ text: z.string().trim().min(1).max(80).describe("The few words on the thumbnail. A new line breaks it."), tone: tone.optional() });
const titleIn = z.object({ text: z.string().trim().min(1).max(200) });
const outlineIn = z.object({
  angle: z.string().trim().min(1).max(60).describe('The kind of piece, e.g. "How-to", "Reflection", "Myth vs reality".'),
  pitch: z.string().trim().min(1).max(200).describe("One line saying what it is."),
  beats: z.array(z.string().trim().min(1).max(300)).min(1).max(12).describe("The points it makes, in order."),
  fits: z.array(z.string().trim().min(1).max(40)).max(6).optional().describe('Formats it suits, e.g. "YouTube", "LinkedIn", "Short", "X thread".'),
});
const format = z.enum(formatKeys).describe('"x_thread", "linkedin", "short" (a short video), "youtube" or "substack".');
const day = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "Use YYYY-MM-DD.");

export const contentOperations = {
  get_content: defineOperation({
    name: "get_content",
    description:
      "Luke's Content section, where he turns ideas into posts and videos: his packages (each one idea, with where it's at), fresh ideas waiting for him to save or turn down, Radar (timely stories) and what he's asked Claude for that isn't done yet (asks). The Content section replaced the Content project's pipeline: use it, not the pipeline, for content.",
    input: z.object({ search: z.string().max(200).optional().describe("Only packages with these words in the name or notes.") }),
    run: async ({ search }) => getContent({ search }),
  }),

  get_package: defineOperation({
    name: "get_package",
    description:
      "One content package in full: its notes, thumbnails, titles and outlines (each with an id and whether Luke locked it so it stays), its drafts, its formats (X thread, LinkedIn post, Short video, YouTube video, Substack) and what he's asked Claude for on it.",
    input: z.object({ id: packageId }),
    run: async ({ id }) => getPackage(id),
  }),

  create_package: defineOperation({
    name: "create_package",
    description:
      'Add a content package. Ideas you come up with yourself start as fresh ideas (stage "idea", the default for you) for Luke to save or turn down: check get_content_turned_down first so you never suggest one again. Only use stage "saved" when Luke asked for the package.',
    input: z.object({
      title: z.string().trim().min(1).max(500),
      notes: z.string().max(20_000).optional().describe("What it's about, sources, Luke's thoughts, in Markdown."),
      source: z.string().trim().max(100).optional().describe('Where it came from, e.g. "From Radar", "From Luke\'s notes", "From audience questions", "From Luke\'s work".'),
      why: z.string().trim().max(500).optional().describe("Why it's worth making, in a line."),
      stage: z.enum(stages).optional(),
      thumbnail: thumbnailIn.optional().describe("A first thumbnail idea, shown on its card among the fresh ideas."),
    }),
    run: async ({ thumbnail, ...input }, { actor }) => {
      const id = await createPackage(input, actor);
      if (thumbnail) {
        const t = { id: shortId(), text: thumbnail.text, tone: thumbnail.tone ?? "dark", locked: false, by: by(actor), addedAt: new Date().toISOString() };
        await db.update(contentPackages).set({ thumbnails: [t], thumbnailPick: t.id }).where(eq(contentPackages.id, id));
      }
      return getPackage(id);
    },
  }),

  update_package: defineOperation({
    name: "update_package",
    description:
      'Change a package: its name, notes, source, why, the thumbnail Luke picked, which formats show on its Formats step, or its stage ("saved" keeps a fresh idea, "ready" is ready to post, "posted"). titleId makes one of its title ideas its name. Fields left out stay as they are.',
    input: z.object({
      id: packageId,
      title: z.string().trim().min(1).max(500).optional(),
      titleId: z.string().optional().describe("Use this title idea (an id from get_package) as the package's name."),
      notes: z.string().max(20_000).nullable().optional(),
      source: z.string().trim().max(100).nullable().optional(),
      why: z.string().trim().max(500).nullable().optional(),
      thumbnailId: z.string().nullable().optional().describe("The thumbnail idea Luke picked."),
      shownFormats: z.array(format).optional(),
      stage: z.enum(stages).optional(),
    }),
    run: async ({ id, title, titleId, notes, source, why, thumbnailId, shownFormats, stage }) =>
      edit(id, (p) => {
        let name = title;
        if (titleId) {
          const t = p.titles.find((x) => x.id === titleId);
          if (!t) throw new OperationError(`There's no title with id "${titleId}" on this package.`, 404);
          name = t.text;
        }
        return {
          ...(name !== undefined && { title: name }),
          ...(notes !== undefined && { notes: notes?.trim() || null }),
          ...(source !== undefined && { source: source || null }),
          ...(why !== undefined && { why: why || null }),
          ...(thumbnailId !== undefined && { thumbnailPick: thumbnailId }),
          ...(shownFormats !== undefined && { shownFormats: formatKeys.filter((k) => shownFormats.includes(k)) }),
          ...(stage !== undefined && { stage }),
        };
      }),
  }),

  delete_package: defineOperation({
    name: "delete_package",
    description: "Delete a package. Only when Luke asks. undo: true brings it back.",
    input: z.object({ id: packageId, undo: z.boolean().optional() }),
    run: async ({ id, undo }) => {
      const [r] = await db
        .update(contentPackages)
        .set({ deletedAt: undo ? null : new Date() })
        .where(eq(contentPackages.id, id))
        .returning({ id: contentPackages.id, title: contentPackages.title });
      if (!r) throw new OperationError("That package doesn't exist.", 404);
      return { ...r, deleted: !undo };
    },
  }),

  turn_down_idea: defineOperation({
    name: "turn_down_idea",
    description:
      "Turn down a fresh idea (Luke's Not for me): it's hidden but kept, so it's never suggested again. undo: true brings it back. Only when Luke asks.",
    input: z.object({ id: packageId, reason: z.string().trim().max(500).optional(), undo: z.boolean().optional() }),
    run: async ({ id, reason, undo }) => {
      const [r] = await db
        .update(contentPackages)
        .set(undo ? { rejectedAt: null, rejectReason: null } : { rejectedAt: new Date(), rejectReason: reason || null })
        .where(and(eq(contentPackages.id, id), isNull(contentPackages.deletedAt)))
        .returning({ id: contentPackages.id, title: contentPackages.title });
      if (!r) throw new OperationError("That idea doesn't exist.", 404);
      return { ...r, turnedDown: !undo };
    },
  }),

  get_content_turned_down: defineOperation({
    name: "get_content_turned_down",
    description: "Content ideas Luke turned down (titles and his reasons), including ones from the old Content pipeline. Check before suggesting ideas, and never suggest these again.",
    input: z.object({}),
    run: async () => listTurnedDown(),
  }),

  mark_package_seen: defineOperation({
    name: "mark_package_seen",
    description: "Clears the New marks on a package's ideas. The app does this when Luke opens it.",
    input: z.object({ id: packageId }),
    run: async ({ id }) => {
      await row(id);
      await db.update(contentPackages).set({ seenAt: new Date() }).where(eq(contentPackages.id, id));
      return { seen: id };
    },
  }),

  add_package_ideas: defineOperation({
    name: "add_package_ideas",
    description:
      'Add thumbnail, title or outline ideas to a package. With replaceUnlocked, the ones Luke didn\'t lock are swapped for these (what "more" means: locked ones always stay). Thumbnails are a few words on a plain black, grey or white tile, like a video thumbnail.',
    input: z.object({
      id: packageId,
      thumbnails: z.array(thumbnailIn).max(12).optional(),
      titles: z.array(titleIn).max(12).optional(),
      outlines: z.array(outlineIn).max(8).optional(),
      replaceUnlocked: z.boolean().optional().describe("Swap out the unlocked ideas of each kind given. Defaults to false (just add)."),
    }),
    run: async ({ id, thumbnails, titles, outlines, replaceUnlocked }, { actor }) => {
      const who = by(actor);
      const now = new Date().toISOString();
      const keep = <T extends { locked: boolean }>(list: T[]) => (replaceUnlocked ? list.filter((x) => x.locked) : list);
      return edit(id, (p) => {
        const patch: Partial<Row> = {};
        if (thumbnails) patch.thumbnails = [...keep(p.thumbnails), ...thumbnails.map((t) => ({ id: shortId(), text: t.text, tone: t.tone ?? "dark", locked: false, by: who, addedAt: now }))];
        if (titles) patch.titles = [...keep(p.titles), ...titles.map((t) => ({ id: shortId(), text: t.text, locked: false, by: who, addedAt: now }))];
        if (outlines)
          patch.outlines = [
            ...keep(p.outlines),
            ...outlines.map((o) => ({ id: shortId(), angle: o.angle, pitch: o.pitch, beats: o.beats, fits: o.fits ?? [], locked: false, by: who, addedAt: now })),
          ];
        if (patch.thumbnails && !patch.thumbnails.some((t) => t.id === p.thumbnailPick)) patch.thumbnailPick = patch.thumbnails[0]?.id ?? null;
        return patch;
      });
    },
  }),

  update_package_idea: defineOperation({
    name: "update_package_idea",
    description: "Change one thumbnail, title or outline idea on a package: lock it so it stays (or unlock it), or change its words. Only lock or unlock when Luke asks.",
    input: z.object({
      id: packageId,
      kind,
      ideaId: z.string().describe("The idea's id, from get_package."),
      locked: z.boolean().optional(),
      text: z.string().trim().min(1).max(200).optional().describe("A thumbnail's or title's words."),
      tone: tone.optional(),
      angle: z.string().trim().min(1).max(60).optional(),
      pitch: z.string().trim().min(1).max(200).optional(),
      beats: z.array(z.string().trim().min(1).max(300)).min(1).max(12).optional(),
      fits: z.array(z.string().trim().min(1).max(40)).max(6).optional(),
    }),
    run: async ({ id, kind, ideaId, ...change }) =>
      edit(id, (p) => {
        const i = findOption(p, kind, ideaId);
        const list = [...(p[kind] as object[])] as Record<string, unknown>[];
        list[i] = { ...list[i], ...Object.fromEntries(Object.entries(change).filter(([, v]) => v !== undefined)) };
        return { [kind]: list } as Partial<Row>;
      }),
  }),

  delete_package_idea: defineOperation({
    name: "delete_package_idea",
    description: "Remove one thumbnail, title or outline idea from a package.",
    input: z.object({ id: packageId, kind, ideaId: z.string() }),
    run: async ({ id, kind, ideaId }) =>
      edit(id, (p) => {
        findOption(p, kind, ideaId);
        return { [kind]: (p[kind] as { id: string }[]).filter((o) => o.id !== ideaId) } as Partial<Row>;
      }),
  }),

  save_draft: defineOperation({
    name: "save_draft",
    description:
      "Write or change one of a package's drafts (Markdown, ## headings for its sections). Leave out draftId to start a new one, usually from an outline (outlineId: it starts with the outline's beats as headings). When Luke asks you for a draft, write it in his voice, as something he'll post, then answer his ask with answer_content_ask.",
    input: z.object({
      id: packageId,
      draftId: z.string().optional().describe("The draft to change. Leave out to start a new one."),
      outlineId: z.string().nullable().optional().describe("The outline it's written from."),
      name: z.string().trim().max(80).optional().describe("A short name for its tab, e.g. the outline's angle."),
      body: z.string().max(100_000).optional().describe("The whole draft, in Markdown."),
    }),
    run: async ({ id, draftId, outlineId, name, body }, { actor }) =>
      edit(id, (p) => {
        const now = new Date().toISOString();
        if (!draftId) {
          const outline = outlineId ? p.outlines.find((o) => o.id === outlineId) : undefined;
          if (outlineId && !outline) throw new OperationError(`There's no outline with id "${outlineId}" on this package.`, 404);
          // A draft started from an outline locks it, so asking for more outlines keeps it.
          const outlines = outline ? p.outlines.map((o) => (o.id === outline.id ? { ...o, locked: true } : o)) : p.outlines;
          const fresh: PackageDraft = {
            id: shortId(),
            outlineId: outline?.id ?? null,
            name: name || outline?.angle || "Draft",
            body: body ?? (outline ? outline.beats.map((b) => `## ${b}\n\n`).join("") : ""),
            by: by(actor),
            updatedAt: now,
          };
          return { drafts: [...p.drafts, fresh], outlines };
        }
        const i = p.drafts.findIndex((d) => d.id === draftId);
        if (i < 0) throw new OperationError(`There's no draft with id "${draftId}" on this package.`, 404);
        const drafts = [...p.drafts];
        drafts[i] = {
          ...drafts[i],
          ...(name !== undefined && { name }),
          ...(body !== undefined && { body }),
          ...(outlineId !== undefined && { outlineId }),
          by: by(actor),
          updatedAt: now,
        };
        return { drafts };
      }),
  }),

  delete_draft: defineOperation({
    name: "delete_draft",
    description: "Remove one of a package's drafts. Only when Luke asks.",
    input: z.object({ id: packageId, draftId: z.string() }),
    run: async ({ id, draftId }) => edit(id, (p) => ({ drafts: p.drafts.filter((d) => d.id !== draftId) })),
  }),

  update_format: defineOperation({
    name: "update_format",
    description:
      "Write or change one format of a package (x_thread, linkedin, short, youtube, substack): its text, whether it's ready, and the day it posts. Write each format from the package's draft, in Luke's voice, as he'd post it: an X thread as numbered posts with a blank line between, a Short or YouTube video as a script with timings or chapters.",
    input: z.object({
      id: packageId,
      format,
      text: z.string().max(50_000).optional(),
      status: z.enum(["draft", "ready"]).optional(),
      postOn: day.nullable().optional().describe("The day it goes out, YYYY-MM-DD."),
    }),
    run: async ({ id, format, text, status, postOn }, { actor }) =>
      edit(id, (p) => {
        const was: PackageFormat = p.formats[format] ?? { text: "", status: "draft", postOn: null, by: "user", updatedAt: "" };
        const next: PackageFormat = {
          text: text ?? was.text,
          status: status ?? was.status,
          postOn: postOn !== undefined ? postOn : was.postOn,
          by: text !== undefined ? by(actor) : was.by,
          updatedAt: new Date().toISOString(),
        };
        const shownFormats = p.shownFormats.includes(format) ? p.shownFormats : formatKeys.filter((k) => k === format || p.shownFormats.includes(k));
        return { formats: { ...p.formats, [format]: next }, shownFormats };
      }),
  }),

  ask_claude_for_content: defineOperation({
    name: "ask_claude_for_content",
    description:
      'Ask Claude for something in the Content section, as Luke\'s buttons there do: more fresh ideas (about "ideas"), packaging for a package ("package": thumbnails, titles and outlines), more thumbnails, titles or outlines, a draft ("draft", target: an outline id to write from or a draft id to change), a change to a format ("format", target: its key) or more Radar stories ("radar"). It waits for the next check-in.',
    input: z.object({
      about: z.enum(askAbouts),
      id: packageId.optional().describe("The package it's about. Not needed for ideas or radar."),
      target: z.string().max(100).optional(),
      text: z.string().max(4000).optional().describe('What Luke wants, in his words, e.g. "more beginner friendly".'),
    }),
    run: async ({ about, id, target, text }) => {
      if (!id && about !== "ideas" && about !== "radar") throw new OperationError(`Asking about ${about} needs the package's id.`);
      return ask({ packageId: id, about, target, text });
    },
  }),

  cancel_content_ask: defineOperation({
    name: "cancel_content_ask",
    description: "Take back one of Luke's Content asks before Claude does it.",
    input: z.object({ askId: z.uuid() }),
    run: async ({ askId }) => {
      const [r] = await db
        .delete(contentRequests)
        .where(and(eq(contentRequests.id, askId), eq(contentRequests.status, "open")))
        .returning({ id: contentRequests.id });
      if (!r) throw new OperationError("That ask is done already, or doesn't exist.", 404);
      return { cancelled: askId };
    },
  }),

  list_content_asks: defineOperation({
    name: "list_content_asks",
    description:
      'What Luke has asked Claude for in the Content section. open: true gives only the ones still waiting (get_inbox lists those too). Do each with the content tools (add_package_ideas with replaceUnlocked for "more", save_draft, update_format, create_package for ideas, save_radar_stories), following the Content ideas and Content packaging skills, then answer_content_ask.',
    input: z.object({ open: z.boolean().optional(), id: packageId.optional().describe("Only this package's.") }),
    run: async ({ open, id }) => listAsks({ open, packageId: id }),
  }),

  answer_content_ask: defineOperation({
    name: "answer_content_ask",
    description:
      "Mark one of Luke's Content asks done once you've done it, with a short reply saying what you did (it shows beside his ask, and his phone gets a notification).",
    input: z.object({ askId: z.uuid(), reply: z.string().trim().min(1).max(2000) }),
    run: async ({ askId, reply }) => {
      const [r] = await db.update(contentRequests).set({ status: "done", reply, doneAt: new Date() }).where(eq(contentRequests.id, askId)).returning();
      if (!r) throw new OperationError("That ask doesn't exist.", 404);
      const title = r.about === "ideas" ? "New content ideas" : r.about === "radar" ? "New on Radar" : "Content";
      await sendPush({ title, body: reply, url: r.packageId ? `/content/${r.packageId}` : "/content", tag: `content-${r.id}` }).catch(() => 0);
      return toAsk(r);
    },
  }),

  list_radar: defineOperation({
    name: "list_radar",
    description: "The Content section's Radar: timely stories from the last two weeks that Luke hasn't turned down, newest first, and which he made into packages.",
    input: z.object({}),
    run: async () => listRadar(),
  }),

  save_radar_stories: defineOperation({
    name: "save_radar_stories",
    description:
      "Add timely stories to Radar for Luke to make content from: news his audience (designers) would care about. Write each up plainly: a headline, what happened in two or three short paragraphs, and why it matters to his audience. A headline already on Radar is skipped.",
    input: z.object({
      stories: z
        .array(
          z.object({
            category: z.string().trim().max(40).describe('A short topic, e.g. "AI tools", "Platforms", "Industry", "Craft".'),
            headline: z.string().trim().min(1).max(300),
            summary: z.string().trim().max(4000).describe("What happened, in short paragraphs with blank lines between."),
            why: z.string().trim().max(1000).describe("Why it matters to Luke's audience."),
            links: z.array(z.object({ title: z.string().trim().max(300), url: z.url(), site: z.string().trim().max(80).optional() })).max(8).optional(),
            at: z.iso.datetime({ offset: true }).optional().describe("When the story broke. Defaults to now."),
          }),
        )
        .min(1)
        .max(30),
    }),
    run: async ({ stories }, { actor }) => {
      const made = madeByColumns(actor);
      const rows = await db
        .insert(radarStories)
        .values(
          stories.map((s) => ({
            category: s.category,
            headline: s.headline,
            summary: s.summary,
            why: s.why,
            links: s.links ?? [],
            storyAt: s.at ? new Date(s.at) : new Date(),
            createdByKind: made.createdByKind,
            createdByName: made.createdByName,
            createdByRoutine: made.createdByRoutine,
          })),
        )
        .onConflictDoNothing()
        .returning({ id: radarStories.id });
      return { added: rows.length, skipped: stories.length - rows.length };
    },
  }),

  dismiss_radar_story: defineOperation({
    name: "dismiss_radar_story",
    description: "Take a story off Radar (Luke's Not for me). undo: true puts it back.",
    input: z.object({ id: z.uuid(), undo: z.boolean().optional() }),
    run: async ({ id, undo }) => {
      const [r] = await db
        .update(radarStories)
        .set({ dismissedAt: undo ? null : new Date() })
        .where(eq(radarStories.id, id))
        .returning({ id: radarStories.id });
      if (!r) throw new OperationError("That Radar story doesn't exist.", 404);
      return { id, dismissed: !undo };
    },
  }),

  package_radar_story: defineOperation({
    name: "package_radar_story",
    description: "Make a Radar story into a package (Luke's Package this) and ask Claude to package it (thumbnails, titles, outlines). If it already has one, returns that.",
    input: z.object({ id: z.uuid() }),
    run: async ({ id }, { actor }) => {
      const [story] = await db.select().from(radarStories).where(eq(radarStories.id, id)).limit(1);
      if (!story) throw new OperationError("That Radar story doesn't exist.", 404);
      if (story.packageId) {
        const existing = await getPackage(story.packageId).catch(() => null);
        if (existing) return existing;
      }
      const links = story.links.map((l) => `- [${l.title}](${l.url})`).join("\n");
      const notes = [story.summary, links].filter(Boolean).join("\n\n");
      const pid = await createPackage({ title: story.headline, notes, source: "From Radar", why: story.why, stage: "saved" }, actor);
      await db.update(radarStories).set({ packageId: pid }).where(eq(radarStories.id, id));
      if (actor.kind === "user") await ask({ packageId: pid, about: "package" });
      return getPackage(pid);
    },
  }),
};
