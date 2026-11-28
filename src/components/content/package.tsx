"use client";

import { ArrowLeft, Check, ChevronDown, ChevronLeft, ChevronRight, ChevronsRight, Copy, Plus, Sparkles, Trash2 } from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import { showToast } from "@/components/shell/toast";
import { TaskNotes } from "@/components/tasks/task-notes";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { contextMenu } from "@/components/ui/context-menu";
import { Segmented } from "@/components/ui/segmented";
import type { ContentAsk, FormatKey, Package, Stage } from "@/core/content";
import { op } from "@/lib/ops-client";
import { cn } from "@/lib/utils";
import { AskBox, AskThread, LockButton, NewTag, Thumb, Waiting, type Tone } from "./bits";

type Step = "packaging" | "draft" | "formats";
type Format = Package["formats"][number];

const stageLabel: Record<Stage, string> = { idea: "Fresh idea", saved: "In progress", ready: "Ready to post", posted: "Posted" };

/** Saves a value a moment after it stops changing, and on leaving. */
function useAutosave<T>(value: T, save: (v: T) => Promise<unknown>, delay = 700) {
  const saved = useRef(JSON.stringify(value));
  const latest = useRef({ value, save });
  useEffect(() => {
    latest.current = { value, save };
  });
  const flush = useCallback(() => {
    const key = JSON.stringify(latest.current.value);
    if (key === saved.current) return;
    saved.current = key;
    void latest.current.save(latest.current.value).catch((err: Error) => showToast(`Couldn't save. ${err.message}`));
  }, []);
  useEffect(() => {
    if (JSON.stringify(value) === saved.current) return;
    const t = setTimeout(flush, delay);
    return () => clearTimeout(t);
  }, [value, flush, delay]);
  useEffect(() => flush, [flush]);
}

export function PackageView({ initial, step: firstStep }: { initial: Package; step: Step }) {
  const router = useRouter();
  const [pkg, setPkg] = useState(initial);
  const [step, setStep] = useState<Step>(firstStep);
  const [title, setTitle] = useState(initial.title);

  // Opening it clears Claude's New marks, for next time.
  useEffect(() => {
    void op("mark_package_seen", { id: initial.id }).catch(() => {});
  }, [initial.id]);

  useAutosave(title, async (t) => {
    if (t.trim()) setPkg(await op("update_package", { id: pkg.id, title: t.trim() }));
  });

  const run = useCallback(async (work: Promise<Package>) => {
    try {
      const next = await work;
      setPkg(next);
      return next;
    } catch (err) {
      showToast((err as Error).message);
    }
  }, []);

  const asking = useCallback(
    async (about: ContentAsk["about"], text = "", target?: string) => {
      try {
        const a = await op("ask_claude_for_content", { about, id: pkg.id, text, target });
        setPkg((p) => ({ ...p, asks: [a as unknown as ContentAsk, ...p.asks] }));
      } catch (err) {
        showToast(`Couldn't ask Claude. ${(err as Error).message}`);
      }
    },
    [pkg.id],
  );
  const cancelled = (id: string) => setPkg((p) => ({ ...p, asks: p.asks.filter((a) => a.id !== id) }));

  function go(s: Step) {
    setStep(s);
    window.history.replaceState(null, "", `/content/${pkg.id}${s === "packaging" ? "?step=packaging" : `?step=${s}`}`);
  }

  const kept = [
    [pkg.thumbnails.filter((t) => t.locked).length, "thumbnail"],
    [pkg.titles.filter((t) => t.locked).length, "title"],
    [pkg.outlines.filter((t) => t.locked).length, "outline"],
  ]
    .filter(([n]) => n)
    .map(([n, w]) => `${n} ${w}${n === 1 ? "" : "s"}`);

  const menu = contextMenu(() => [
    ...(["saved", "ready", "posted"] as const).map((s) => ({
      label: stageLabel[s],
      icon: pkg.stage === s ? Check : undefined,
      onSelect: () => void run(op("update_package", { id: pkg.id, stage: s })),
    })),
    "-",
    {
      label: "Delete package",
      icon: Trash2,
      onSelect: () => {
        void op("delete_package", { id: pkg.id }).then(() => {
          showToast("Package deleted", async () => {
            await op("delete_package", { id: pkg.id, undo: true });
            router.push(`/content/${pkg.id}`);
          });
          router.push("/content");
        });
      },
    },
  ]);

  return (
    <div className="flex min-w-0 grow flex-col">
      <header className="flex shrink-0 flex-wrap items-center gap-x-3 gap-y-2 border-b border-stroke bg-muted px-3 pt-[max(env(safe-area-inset-top),0.5rem)] pb-2 md:h-14 md:flex-nowrap md:px-6 md:py-0">
        <Link href={pkg.stage === "idea" ? "/content?view=ideas" : "/content"} className="flex h-11 items-center gap-1.5 rounded-lg px-2 text-preview text-subtle-foreground hover:bg-selected md:h-9">
          <ArrowLeft className="size-4" aria-hidden />
          Content
        </Link>
        <Segmented<Step>
          value={step}
          onChange={go}
          className="order-last w-full md:order-none md:mx-auto md:w-auto"
          options={[
            { value: "packaging", label: "Packaging" },
            { value: "draft", label: "Draft" },
            { value: "formats", label: "Formats" },
          ]}
        />
        <span className="grow md:hidden" />
        <span className="hidden text-meta text-muted-foreground lg:block">{kept.length ? `${kept.join(", ")} kept` : ""}</span>
        <button
          type="button"
          onClick={(e) => menu.onContextMenu?.(e as unknown as React.MouseEvent<HTMLElement>)}
          className="flex h-11 items-center gap-1 rounded-lg px-2.5 text-preview text-subtle-foreground hover:bg-selected md:h-9"
        >
          {stageLabel[pkg.stage]}
          <ChevronDown className="size-4" aria-hidden />
        </button>
      </header>

      <div className="flex flex-col gap-6 px-5 pt-6 pb-[calc(7rem+var(--player-space))] md:px-10 md:pt-8 md:pb-12">
        {pkg.stage === "idea" && (
          <div className="flex flex-wrap items-center gap-3 rounded-xl bg-muted px-4 py-3">
            <span className="grow text-control text-foreground">A fresh idea from Claude.</span>
            <Button size="sm" onClick={() => void run(op("update_package", { id: pkg.id, stage: "saved" }))}>
              Save
            </Button>
            <Button variant="ghost" size="sm" onClick={() => void op("turn_down_idea", { id: pkg.id }).then(() => router.push("/content?view=ideas"))}>
              Not for me
            </Button>
          </div>
        )}
        {step === "packaging" && <Packaging pkg={pkg} title={title} setTitle={setTitle} run={run} ask={asking} onCancelled={cancelled} onDraft={() => go("draft")} />}
        {step === "draft" && <Drafts pkg={pkg} run={run} ask={asking} onCancelled={cancelled} goPackaging={() => go("packaging")} goFormats={() => go("formats")} />}
        {step === "formats" && <Formats pkg={pkg} run={run} ask={asking} onCancelled={cancelled} goDraft={() => go("draft")} />}
      </div>
    </div>
  );
}

type Run = (work: Promise<Package>) => Promise<Package | undefined>;
type Ask = (about: ContentAsk["about"], text?: string, target?: string) => Promise<void>;

// ---------- Packaging ----------

function Packaging({
  pkg,
  title,
  setTitle,
  run,
  ask,
  onCancelled,
  onDraft,
}: {
  pkg: Package;
  title: string;
  setTitle: (t: string) => void;
  run: Run;
  ask: Ask;
  onCancelled: (id: string) => void;
  onDraft: () => void;
}) {
  const hero = pkg.thumbnails.find((t) => t.id === pkg.thumbnailId) ?? pkg.thumbnails[0];
  const waiting = (about: ContentAsk["about"]) => pkg.asks.some((a) => a.status === "open" && (a.about === about || a.about === "package"));
  const lock = (kind: "thumbnails" | "titles" | "outlines", ideaId: string, locked: boolean) =>
    void run(op("update_package_idea", { id: pkg.id, kind, ideaId, locked }));
  const remove = (kind: "thumbnails" | "titles" | "outlines", ideaId: string) => void run(op("delete_package_idea", { id: pkg.id, kind, ideaId }));
  const empty = !pkg.thumbnails.length && !pkg.titles.length && !pkg.outlines.length;
  const packageAsks = pkg.asks.filter((a) => ["package", "thumbnails", "titles", "outlines"].includes(a.about));

  return (
    <div className="flex flex-col gap-8 lg:flex-row lg:items-start lg:gap-10">
      <div className="flex flex-col gap-4 lg:w-[440px] lg:shrink-0">
        <Thumb text={hero?.text ?? title} tone={hero?.tone ?? "dark"} size="lg" className="text-[36px] md:text-[48px]" />
        <textarea
          value={title}
          onChange={(e) => setTitle(e.target.value.replace(/\n/g, " "))}
          onKeyDown={(e) => e.key === "Enter" && e.preventDefault()}
          rows={1}
          aria-label="Name"
          className="field-sizing-content resize-none bg-transparent text-section leading-tight font-medium tracking-[-0.04em] text-ink outline-none"
        />
        {(pkg.source || pkg.why) && (
          <p className="text-meta text-muted-foreground">
            {pkg.source}
            {pkg.source && pkg.why && " · "}
            {pkg.why}
          </p>
        )}

        <Section
          label="Thumbnails"
          action={
            waiting("thumbnails") ? (
              <Waiting text="Claude's on it" />
            ) : (
              <MoreButton onClick={() => void ask("thumbnails")} locked={pkg.thumbnails.filter((t) => t.locked).length} total={pkg.thumbnails.length} />
            )
          }
        >
          {pkg.thumbnails.length > 0 ? (
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
              {pkg.thumbnails.map((t) => {
                const menu = contextMenu(() => [{ label: "Remove", icon: Trash2, onSelect: () => remove("thumbnails", t.id) }]);
                return (
                  <div key={t.id} className="group relative" {...menu}>
                    <button
                      type="button"
                      onClick={() => void run(op("update_package", { id: pkg.id, thumbnailId: t.id }))}
                      aria-pressed={hero?.id === t.id}
                      aria-label={`Use thumbnail: ${t.text}`}
                      className={cn("block w-full rounded-[11px] p-[3px]", hero?.id === t.id && "ring-2 ring-ink")}
                    >
                      <Thumb text={t.text} tone={t.tone as Tone} size="sm" />
                    </button>
                    <LockButton locked={t.locked} onToggle={() => lock("thumbnails", t.id, !t.locked)} className={cn("absolute top-1.5 right-1.5 size-6", !t.locked && "opacity-0 group-hover:opacity-100 focus-visible:opacity-100 [@media(hover:none)]:opacity-100")} />
                    {t.isNew && <span className="absolute top-2.5 left-2.5 size-2 rounded-full bg-unread ring-2 ring-background" aria-label="New" />}
                  </div>
                );
              })}
            </div>
          ) : (
            <AddOwn placeholder="Words for a thumbnail" onAdd={(text) => run(op("add_package_ideas", { id: pkg.id, thumbnails: [{ text }] }))} />
          )}
        </Section>

        <Section
          label="Titles"
          action={
            waiting("titles") ? (
              <Waiting text="Claude's on it" />
            ) : (
              <MoreButton onClick={() => void ask("titles")} locked={pkg.titles.filter((t) => t.locked).length} total={pkg.titles.length} />
            )
          }
        >
          <Card>
            {pkg.titles.map((t, i) => {
              const on = t.text === pkg.title;
              const menu = contextMenu(() => [{ label: "Remove", icon: Trash2, onSelect: () => remove("titles", t.id) }]);
              return (
                <div key={t.id} className={cn("flex items-center gap-2 pr-3", i > 0 && "border-t")} {...menu}>
                  <button
                    type="button"
                    onClick={() => {
                      setTitle(t.text);
                    }}
                    aria-pressed={on}
                    className={cn("press-tint flex min-h-12 grow items-center gap-3 px-4 py-2.5 text-left text-control text-foreground", on && "bg-muted")}
                  >
                    <span className={cn("size-4 shrink-0 rounded-full border border-stroke-strong", on && "border-[5px] border-ink")} />
                    <span className="grow">{t.text}</span>
                    {t.isNew && <NewTag />}
                  </button>
                  <LockButton locked={t.locked} onToggle={() => lock("titles", t.id, !t.locked)} />
                </div>
              );
            })}
            <AddOwn
              bare
              className={cn(pkg.titles.length > 0 && "border-t")}
              placeholder="Add your own title"
              onAdd={(text) => run(op("add_package_ideas", { id: pkg.id, titles: [{ text }] }))}
            />
          </Card>
        </Section>

        <Section label="Notes">
          <NotesEditor pkg={pkg} run={run} />
        </Section>
      </div>

      <div className="flex min-w-0 grow flex-col gap-3">
        <div className="flex items-baseline gap-3">
          <h2 className="grow text-heading font-medium text-ink">Outlines</h2>
          {waiting("outlines") ? (
            <Waiting text="Claude's on it" />
          ) : (
            pkg.outlines.length > 0 && (
              <MoreButton onClick={() => void ask("outlines")} locked={pkg.outlines.filter((t) => t.locked).length} total={pkg.outlines.length} />
            )
          )}
        </div>
        {empty && !waiting("package") && (
          <Card className="flex flex-col items-start gap-3 px-5 py-6">
            <p className="text-control text-foreground">No packaging yet.</p>
            <Button size="sm" onClick={() => void ask("package")}>
              <Sparkles aria-hidden />
              Ask Claude to package it
            </Button>
          </Card>
        )}
        {pkg.outlines.map((o) => {
          const drafted = pkg.drafts.find((d) => d.outlineId === o.id);
          const menu = contextMenu(() => [{ label: "Remove", icon: Trash2, onSelect: () => remove("outlines", o.id) }]);
          return (
            <Card key={o.id} className={cn("relative flex flex-col gap-2.5 p-4 md:p-5", o.locked && "border-ink")} {...menu}>
              <div className="flex items-start gap-2 pr-20">
                <span className="tag shrink-0">{o.angle}</span>
                <span className="grow text-body leading-snug font-medium text-ink">{o.pitch}</span>
                {o.isNew && <NewTag />}
              </div>
              <LockButton locked={o.locked} label onToggle={() => lock("outlines", o.id, !o.locked)} className="absolute top-4 right-4" />
              <ol className="flex flex-col gap-1">
                {o.beats.map((b, i) => (
                  <li key={i} className="flex gap-2.5 text-preview leading-relaxed text-foreground">
                    <span className="w-4 shrink-0 text-muted-foreground">{i + 1}</span>
                    <span>{b}</span>
                  </li>
                ))}
              </ol>
              <div className="flex flex-wrap items-center gap-1.5">
                {o.fits.map((f) => (
                  <span key={f} className="tag">
                    {f}
                  </span>
                ))}
                <span className="grow" />
                {drafted ? (
                  <Button size="sm" onClick={onDraft}>
                    Open draft
                  </Button>
                ) : (
                  <Button
                    variant="outline"
                    size="sm"
                    onClick={() =>
                      void run(op("save_draft", { id: pkg.id, outlineId: o.id })).then((next) => {
                        if (!next) return;
                        onDraft();
                      })
                    }
                  >
                    Start a draft
                  </Button>
                )}
              </div>
            </Card>
          );
        })}
        <AskBox placeholder="Steer the next ones, like “more beginner friendly”" onSend={(text) => ask(pkg.outlines.length ? "outlines" : "package", text)} />
        <AskThread asks={packageAsks} onCancelled={onCancelled} />
      </div>
    </div>
  );
}

function Section({ label, action, children }: { label: string; action?: React.ReactNode; children: React.ReactNode }) {
  return (
    <section className="mt-2 flex flex-col gap-2">
      <div className="flex min-h-9 items-center gap-2">
        <h3 className="grow text-tag font-medium tracking-[0.02em] text-muted-foreground uppercase">{label}</h3>
        {action}
      </div>
      {children}
    </section>
  );
}

function MoreButton({ onClick, locked, total }: { onClick: () => void; locked: number; total: number }) {
  if (total > 0 && locked === total) return <span className="text-meta text-muted-foreground">All locked</span>;
  return (
    <Button variant="ghost" size="sm" onClick={onClick} className="h-9 px-2 text-meta">
      <Sparkles aria-hidden />
      {total ? (locked ? `More · ${locked} locked stay` : "More") : "Ask Claude"}
    </Button>
  );
}

function AddOwn({ placeholder, onAdd, bare, className }: { placeholder: string; onAdd: (text: string) => Promise<unknown>; bare?: boolean; className?: string }) {
  const [text, setText] = useState("");
  return (
    <form
      className={cn("flex items-center gap-2", bare ? "px-4" : "", className)}
      onSubmit={(e) => {
        e.preventDefault();
        if (!text.trim()) return;
        void onAdd(text.trim());
        setText("");
      }}
    >
      <Plus className="size-4 shrink-0 text-icon" aria-hidden />
      <input
        value={text}
        onChange={(e) => setText(e.target.value)}
        placeholder={placeholder}
        aria-label={placeholder}
        className={cn("h-12 min-w-0 grow bg-transparent text-control outline-none placeholder:text-muted-foreground", !bare && "rounded-lg border px-3")}
      />
    </form>
  );
}

function NotesEditor({ pkg, run }: { pkg: Package; run: Run }) {
  const [notes, setNotes] = useState(pkg.notes ?? "");
  useAutosave(notes, (n) => run(op("update_package", { id: pkg.id, notes: n || null })));
  return (
    <div className="rounded-xl border px-4 pt-2">
      <TaskNotes value={pkg.notes ?? ""} onChange={setNotes} placeholder="What it's about, sources, thoughts…" />
    </div>
  );
}

// ---------- Draft ----------

function Drafts({
  pkg,
  run,
  ask,
  onCancelled,
  goPackaging,
  goFormats,
}: {
  pkg: Package;
  run: Run;
  ask: Ask;
  onCancelled: (id: string) => void;
  goPackaging: () => void;
  goFormats: () => void;
}) {
  const [openId, setOpenId] = useState(pkg.drafts.at(-1)?.id ?? null);
  const draft = pkg.drafts.find((d) => d.id === openId) ?? pkg.drafts.at(-1);
  const outline = draft?.outlineId ? pkg.outlines.find((o) => o.id === draft.outlineId) : undefined;

  if (!draft)
    return (
      <div className="mx-auto flex max-w-md flex-col items-center gap-3 py-20 text-center">
        <p className="text-heading font-medium text-ink">No draft yet</p>
        <p className="text-preview text-muted-foreground">Start one from an outline, or write from scratch.</p>
        <div className="flex gap-2">
          <Button variant="outline" size="sm" onClick={goPackaging}>
            Outlines
          </Button>
          <Button size="sm" onClick={() => void run(op("save_draft", { id: pkg.id }))}>
            Blank draft
          </Button>
        </div>
      </div>
    );

  const draftAsks = pkg.asks.filter((a) => a.about === "draft" && (a.target === draft.id || a.target === draft.outlineId));
  return (
    <div className="mx-auto flex w-full max-w-[720px] flex-col gap-5">
      <div className="flex flex-wrap items-center gap-1.5">
        {pkg.drafts.map((d) => (
          <button
            key={d.id}
            type="button"
            onClick={() => setOpenId(d.id)}
            aria-pressed={d.id === draft.id}
            className={cn("inline-flex h-9 items-center gap-1.5 rounded-lg px-3 text-meta", d.id === draft.id ? "bg-ink font-medium text-background" : "border bg-card text-muted-foreground hover:bg-muted")}
          >
            {d.name}
            {d.isNew && <span className="size-1.5 rounded-full bg-unread" aria-label="New" />}
          </button>
        ))}
        <button
          type="button"
          onClick={() => void run(op("save_draft", { id: pkg.id })).then((p) => p && setOpenId(p.drafts.at(-1)!.id))}
          aria-label="New draft"
          title="New draft"
          className="inline-flex size-9 items-center justify-center rounded-lg text-icon hover:bg-muted"
        >
          <Plus className="size-4" aria-hidden />
        </button>
        <span className="grow" />
        <span className="text-meta text-muted-foreground">{wordsIn(draft.body)} words</span>
      </div>
      <h1 className="text-[30px] leading-tight font-medium tracking-[-0.045em] text-ink md:text-[36px]">{pkg.title}</h1>
      {outline && (
        <details className="rounded-xl bg-muted px-4 py-3 text-preview text-foreground">
          <summary className="cursor-pointer text-meta text-muted-foreground">
            {outline.angle} · {outline.pitch}
          </summary>
          <ol className="mt-2 flex list-decimal flex-col gap-1 pl-5">
            {outline.beats.map((b, i) => (
              <li key={i}>{b}</li>
            ))}
          </ol>
        </details>
      )}
      <DraftEditor key={draft.id + draft.updatedAt.slice(0, 0)} pkg={pkg} draftId={draft.id} body={draft.body} run={run} />
      <div className="flex flex-col gap-3 border-t pt-5">
        <div className="flex flex-wrap gap-1.5">
          {["Write it for me", "Tighten it", "Plainer words", "Stronger opening"].map((q) => (
            <Button key={q} variant="outline" size="sm" className="h-9 text-meta" onClick={() => void ask("draft", q, draft.id)}>
              <Sparkles aria-hidden />
              {q}
            </Button>
          ))}
        </div>
        <AskBox placeholder="Ask Claude to change this draft" onSend={(text) => ask("draft", text, draft.id)} />
        <AskThread asks={draftAsks} onCancelled={onCancelled} />
      </div>
      <div className="flex justify-end">
        <Button onClick={goFormats}>
          Next: formats
          <ChevronRight aria-hidden />
        </Button>
      </div>
    </div>
  );
}

function wordsIn(md: string) {
  return md.replace(/[#*_>`-]/g, " ").split(/\s+/).filter(Boolean).length;
}

function DraftEditor({ pkg, draftId, body, run }: { pkg: Package; draftId: string; body: string; run: Run }) {
  const [text, setText] = useState(body);
  useAutosave(text, (b) => run(op("save_draft", { id: pkg.id, draftId, body: b })));
  return <TaskNotes value={body} onChange={setText} placeholder="Write the draft…" label="Draft" className="draft-body" />;
}

// ---------- Formats ----------

const meta: Record<FormatKey, string> = { x_thread: "X", linkedin: "LinkedIn", short: "Short", youtube: "YouTube", substack: "Substack" };
const quickAsks = ["Shorter", "Punchier opening", "End with a question", "Plainer words"];

function Formats({ pkg, run, ask, onCancelled, goDraft }: { pkg: Package; run: Run; ask: Ask; onCancelled: (id: string) => void; goDraft: () => void }) {
  const [openKey, setOpenKey] = useState<FormatKey | null>(null);
  const shown = pkg.formats.filter((f) => f.shown);
  const open = shown.find((f) => f.key === openKey) ?? null;
  const toggle = (key: FormatKey) => {
    const next = pkg.formats.filter((f) => (f.key === key ? !f.shown : f.shown)).map((f) => f.key);
    void run(op("update_package", { id: pkg.id, shownFormats: next }));
  };
  const hasDraft = pkg.drafts.some((d) => d.body.trim());

  return (
    <div className="flex flex-col gap-5">
      <div className="-mx-5 flex items-center gap-1.5 overflow-x-auto px-5 md:mx-0 md:flex-wrap md:px-0">
        {pkg.formats.map((f) => (
          <button
            key={f.key}
            type="button"
            onClick={() => toggle(f.key)}
            aria-pressed={f.shown}
            className={cn("inline-flex h-9 shrink-0 items-center rounded-lg px-3 text-meta whitespace-nowrap md:h-8", f.shown ? "bg-ink font-medium text-background" : "border bg-card text-muted-foreground hover:bg-muted")}
          >
            {f.name}
          </button>
        ))}
      </div>
      <div className="flex flex-wrap items-start gap-4">
        {shown.map((f) => {
          const waiting = pkg.asks.some((a) => a.status === "open" && a.about === "format" && a.target === f.key);
          return (
            <button
              key={f.key}
              type="button"
              onClick={() => setOpenKey(f.key)}
              className={cn(
                "flex w-full flex-col gap-2.5 rounded-xl border border-stroke bg-card p-4 text-left hover:border-ink sm:w-[330px]",
                f.key === "short" && "sm:w-[210px]",
                open?.key === f.key && "ring-2 ring-ink",
              )}
            >
              <span className="flex items-center gap-2">
                <span className={cn("size-8 shrink-0 bg-selected", f.key === "linkedin" ? "rounded-md" : "rounded-full")} />
                <span className="text-preview font-medium text-ink">Luke Lewis</span>
                <span className="grow text-meta text-muted-foreground">· {meta[f.key]}</span>
                {f.status === "ready" && <span className="tag">Ready</span>}
              </span>
              {f.key === "short" ? (
                <div className="flex aspect-[9/16] w-full flex-col justify-end rounded-2xl bg-[#121212] p-4 text-[17px] leading-tight font-medium text-white">
                  {firstLine(f.text) || pkg.title}
                </div>
              ) : f.key === "youtube" ? (
                <>
                  <Thumb text={(pkg.thumbnails.find((t) => t.id === pkg.thumbnailId) ?? pkg.thumbnails[0])?.text ?? pkg.title} size="sm" tone={(pkg.thumbnails.find((t) => t.id === pkg.thumbnailId) ?? pkg.thumbnails[0])?.tone ?? "dark"} />
                  <span className="text-preview font-medium text-ink">{pkg.title}</span>
                </>
              ) : null}
              {f.key !== "short" && (
                <span className={cn("line-clamp-8 text-preview leading-relaxed whitespace-pre-line", f.text ? "text-foreground" : "text-muted-foreground")}>
                  {f.text || "Not written yet."}
                </span>
              )}
              {waiting && <Waiting text="Claude's on it" />}
            </button>
          );
        })}
      </div>
      <div className="flex flex-wrap items-center gap-2 rounded-xl bg-muted px-4 py-3">
        <span className="grow text-preview text-foreground">{hasDraft ? "Every format starts from the draft." : "Write a draft first, then make each format from it."}</span>
        <Button variant="outline" size="sm" onClick={goDraft}>
          <ChevronLeft aria-hidden />
          Draft
        </Button>
        {hasDraft && shown.some((f) => !f.text && !pkg.asks.some((a) => a.status === "open" && a.about === "format" && a.target === f.key)) && (
          <Button
            variant="outline"
            size="sm"
            onClick={() => shown.filter((f) => !f.text).forEach((f) => void ask("format", "", f.key))}
          >
            <Sparkles aria-hidden />
            Write the empty ones
          </Button>
        )}
        <Button size="sm" onClick={() => void run(op("update_package", { id: pkg.id, stage: pkg.stage === "ready" ? "saved" : "ready" }))}>
          {pkg.stage === "ready" ? (
            <>
              <Check aria-hidden />
              Ready to post
            </>
          ) : (
            "Mark ready"
          )}
        </Button>
      </div>
      {open && (
        <FormatSheet
          key={open.key}
          pkg={pkg}
          format={open}
          run={run}
          ask={ask}
          onCancelled={onCancelled}
          onClose={() => setOpenKey(null)}
          onStep={(d) => {
            const i = shown.findIndex((f) => f.key === open.key);
            setOpenKey(shown[(i + d + shown.length) % shown.length].key);
          }}
        />
      )}
    </div>
  );
}

function firstLine(text: string) {
  return text.split("\n").map((l) => l.replace(/^[\d:–\-s ]+/, "").replace(/^[“"]|[”"]$/g, "").trim()).find(Boolean) ?? "";
}

/** One format open in a side panel, like a task: edit it, set when it posts, or ask Claude for a change. */
function FormatSheet({
  pkg,
  format,
  run,
  ask,
  onCancelled,
  onClose,
  onStep,
}: {
  pkg: Package;
  format: Format;
  run: Run;
  ask: Ask;
  onCancelled: (id: string) => void;
  onClose: () => void;
  onStep: (d: 1 | -1) => void;
}) {
  const [text, setText] = useState(format.text);
  // Claude's change arrives as a new version: show it unless Luke is typing.
  const [seen, setSeen] = useState(format.updatedAt);
  if (format.updatedAt !== seen) {
    setSeen(format.updatedAt);
    if (format.by === "agent") setText(format.text);
  }
  useAutosave(text, (t) => run(op("update_format", { id: pkg.id, format: format.key, text: t })));
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && !document.querySelector("dialog[open]") && onClose();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);
  const asks = pkg.asks.filter((a) => a.about === "format" && a.target === format.key);
  const iconButton = "flex size-11 items-center justify-center rounded-lg text-icon hover:bg-muted hover:text-ink md:size-9";
  const count = format.key === "x_thread" ? `${text.split(/\n\s*\n/).filter((p) => p.trim()).length} posts` : `${wordsIn(text)} words`;

  return (
    <aside role="dialog" aria-label={format.name} className="motion-peek fixed inset-0 z-30 flex flex-col bg-background md:left-auto md:w-1/2 md:min-w-[32rem] md:border-l md:border-stroke">
      <div className="flex h-14 shrink-0 items-center gap-0.5 px-2 pt-[env(safe-area-inset-top)] md:px-3">
        <button type="button" onClick={onClose} aria-label="Close" title="Close" className={iconButton}>
          <ChevronDown className="size-[22px] md:hidden" aria-hidden />
          <ChevronsRight className="hidden size-[18px] md:block" aria-hidden />
        </button>
        <span className="grow" />
        <button type="button" onClick={() => onStep(-1)} aria-label="Previous format" title="Previous format" className={iconButton}>
          <ChevronLeft className="size-[18px]" aria-hidden />
        </button>
        <button type="button" onClick={() => onStep(1)} aria-label="Next format" title="Next format" className={iconButton}>
          <ChevronRight className="size-[18px]" aria-hidden />
        </button>
        <Button
          variant="outline"
          size="sm"
          className="ml-1"
          onClick={() => void navigator.clipboard.writeText(text).then(() => showToast("Copied"))}
        >
          <Copy aria-hidden />
          Copy
        </Button>
      </div>
      <div className="min-h-0 grow overflow-y-auto overscroll-contain">
        <div className="mx-auto flex max-w-2xl flex-col gap-5 px-5 pt-1 pb-[max(env(safe-area-inset-bottom),30dvh)] md:px-12">
          <h2 className="text-title font-medium text-ink">{format.name}</h2>
          <div className="flex flex-col">
            <Prop label="Length">{count}</Prop>
            <Prop label="Status">
              <button
                type="button"
                onClick={() => void run(op("update_format", { id: pkg.id, format: format.key, status: format.status === "ready" ? "draft" : "ready" }))}
                className="-ml-2 h-9 rounded-lg px-2 hover:bg-muted"
              >
                {format.status === "ready" ? "Ready" : "Draft"}
              </button>
            </Prop>
            <Prop label="Posts">
              <input
                type="date"
                value={format.postOn ?? ""}
                onChange={(e) => void run(op("update_format", { id: pkg.id, format: format.key, postOn: e.target.value || null }))}
                aria-label="Posts on"
                className="-ml-2 h-9 rounded-lg bg-transparent px-2 hover:bg-muted"
              />
            </Prop>
          </div>
          <textarea
            value={text}
            onChange={(e) => setText(e.target.value)}
            placeholder="Write it here, or ask Claude below."
            aria-label={format.name}
            className="field-sizing-content min-h-60 rounded-xl border bg-[var(--surface-input)] px-4 py-3 text-body leading-relaxed outline-none focus:border-ink"
          />
          <div className="flex flex-wrap gap-1.5">
            {(text.trim() ? quickAsks : ["Write it from the draft"]).map((q) => (
              <Button key={q} variant="outline" size="sm" className="h-9 text-meta" onClick={() => void ask("format", q, format.key)}>
                <Sparkles aria-hidden />
                {q}
              </Button>
            ))}
          </div>
          <section className="flex flex-col gap-3 border-t pt-4">
            <h3 className="flex items-center gap-2 text-preview font-medium text-ink">
              <Sparkles className="size-4" aria-hidden />
              Ask Claude
            </h3>
            <AskBox placeholder="Ask for a change, like “open on the result”" onSend={(t) => ask("format", t, format.key)} button="Send" />
            <AskThread asks={asks} onCancelled={onCancelled} />
          </section>
        </div>
      </div>
    </aside>
  );
}

function Prop({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex min-h-10 items-center gap-2 text-preview">
      <span className="w-28 shrink-0 text-muted-foreground">{label}</span>
      <span className="text-foreground">{children}</span>
    </div>
  );
}


