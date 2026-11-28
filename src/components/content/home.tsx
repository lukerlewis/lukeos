"use client";

import { ArrowUpRight, Bookmark, Plus, Search, Sparkles, Trash2, X } from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useMemo, useState } from "react";
import { showToast } from "@/components/shell/toast";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { contextMenu } from "@/components/ui/context-menu";
import { Dialog } from "@/components/ui/dialog";
import { ClaudeBadge } from "@/components/tasks/made-by";
import type { ContentAsk, getContent, PackageSummary, RadarStory } from "@/core/content";
import { inBackground } from "@/lib/background";
import { op } from "@/lib/ops-client";
import { cn } from "@/lib/utils";
import { edited, ProgressDots, Thumb, Waiting } from "./bits";

type Content = Awaited<ReturnType<typeof getContent>>;

export function ContentHome({ view, content, now }: { view: "packages" | "ideas" | "radar"; content: Content; now: number }) {
  if (view === "ideas") return <FreshIdeas ideas={content.ideas} asks={content.asks} />;
  if (view === "radar") return <Radar stories={content.radar} asks={content.asks} now={now} />;
  return <Packages packages={content.packages} now={now} />;
}

// ---------- New package ----------

export function NewPackageButton() {
  const [open, setOpen] = useState(false);
  return (
    <>
      <Button size="sm" onClick={() => setOpen(true)} className="h-11 md:h-9">
        <Plus aria-hidden />
        New package
      </Button>
      {open && <NewPackageDialog onClose={() => setOpen(false)} />}
    </>
  );
}

function NewPackageDialog({ onClose }: { onClose: () => void }) {
  const router = useRouter();
  const [title, setTitle] = useState("");
  const [packageIt, setPackageIt] = useState(true);
  async function save(e: React.FormEvent) {
    e.preventDefault();
    const clean = title.trim();
    if (!clean) return;
    onClose();
    await inBackground(
      async () => {
        const pkg = await op("create_package", { title: clean, stage: "saved" });
        if (packageIt) await op("ask_claude_for_content", { about: "package", id: pkg.id });
        return pkg;
      },
      { then: (pkg) => router.push(`/content/${pkg.id}`), failure: "Couldn't add the package." },
    );
  }
  return (
    <Dialog label="New package" onClose={onClose}>
      <form onSubmit={save} className="flex flex-col gap-4 p-5">
        <h2 className="text-heading font-medium text-ink">New package</h2>
        <input
          autoFocus
          value={title}
          onChange={(e) => setTitle(e.target.value)}
          placeholder="What's the idea?"
          aria-label="Idea"
          className="h-11 rounded-lg border bg-[var(--surface-input)] px-3 text-body outline-none focus:border-ink"
        />
        <label className="flex items-center gap-2.5 text-control text-subtle-foreground">
          <input type="checkbox" checked={packageIt} onChange={(e) => setPackageIt(e.target.checked)} className="size-4 accent-[var(--ink)]" />
          Ask Claude for thumbnails, titles and outlines
        </label>
        <div className="flex justify-end gap-2">
          <Button variant="ghost" onClick={onClose}>
            Cancel
          </Button>
          <Button type="submit" disabled={!title.trim()}>
            Add
          </Button>
        </div>
      </form>
    </Dialog>
  );
}

// ---------- Packages ----------

function Packages({ packages, now }: { packages: PackageSummary[]; now: number }) {
  const [query, setQuery] = useState("");
  const [gone, setGone] = useState<Set<string>>(new Set());
  const shown = useMemo(() => {
    const q = query.trim().toLowerCase();
    return packages.filter((p) => !gone.has(p.id) && (!q || p.title.toLowerCase().includes(q) || (p.source ?? "").toLowerCase().includes(q)));
  }, [packages, query, gone]);

  return (
    <div className="flex max-w-5xl flex-col gap-3">
      <label className="relative md:w-72">
        <Search className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-icon" aria-hidden />
        <input
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Search packages"
          aria-label="Search packages"
          className="h-11 w-full rounded-lg border bg-[var(--surface-input)] pr-3 pl-9 text-body outline-none focus:border-ink md:h-9 md:text-preview"
        />
      </label>
      {shown.length === 0 ? (
        <Card className="px-6 py-10 text-center text-control text-muted-foreground">{query ? "No packages match." : "No packages yet."}</Card>
      ) : (
        <Card>
          <div className="hidden gap-4 border-b px-4 py-2.5 text-meta text-muted-foreground md:flex">
            <span className="w-24 shrink-0" />
            <span className="grow">Name</span>
            <span className="w-14">Progress</span>
            <span className="w-32">Next</span>
            <span className="w-20 text-right">Edited</span>
          </div>
          <ul>
            {shown.map((p, i) => (
              <PackageRow key={p.id} pkg={p} now={now} first={i === 0} onGone={() => setGone((g) => new Set(g).add(p.id))} />
            ))}
          </ul>
        </Card>
      )}
    </div>
  );
}

function PackageRow({ pkg, now, first, onGone }: { pkg: PackageSummary; now: number; first: boolean; onGone: () => void }) {
  const router = useRouter();
  const menu = contextMenu(() => [
    { label: "Open", icon: ArrowUpRight, onSelect: () => router.push(`/content/${pkg.id}`) },
    "-",
    {
      label: "Delete",
      icon: Trash2,
      onSelect: () => {
        onGone();
        void op("delete_package", { id: pkg.id }).then(() =>
          showToast("Package deleted", async () => {
            await op("delete_package", { id: pkg.id, undo: true });
            router.refresh();
          }),
        );
      },
    },
  ]);
  return (
    <li className={cn(!first && "border-t")}>
      <Link href={`/content/${pkg.id}`} {...menu} className="press-tint flex items-center gap-3 px-4 py-3 md:gap-4">
        <div className="w-20 shrink-0 md:w-24">
          <Thumb text={pkg.thumbnail?.text ?? ""} tone={pkg.thumbnail?.tone ?? "light"} size="xs" className={cn(!pkg.thumbnail && "opacity-60")} />
        </div>
        <div className="flex min-w-0 grow flex-col gap-0.5">
          <span className="flex items-center gap-2">
            {pkg.isNew && <span className="size-2 shrink-0 rounded-full bg-unread" aria-label="New from Claude" />}
            <span className="truncate text-control font-medium text-ink">{pkg.title}</span>
            {pkg.madeBy.kind === "agent" && <ClaudeBadge madeBy={pkg.madeBy} />}
          </span>
          <span className="flex items-center gap-2 text-meta text-muted-foreground">
            {pkg.source && <span className="truncate">{pkg.source}</span>}
            {pkg.waiting > 0 && <Waiting text="Claude's on it" />}
            <span className="flex items-center gap-2 md:hidden">
              <ProgressDots progress={pkg.progress} />
              {pkg.progress.next}
            </span>
          </span>
        </div>
        <span className="hidden w-14 shrink-0 md:block">
          <ProgressDots progress={pkg.progress} />
        </span>
        <span className="hidden w-32 shrink-0 text-meta text-muted-foreground md:block">{pkg.progress.next}</span>
        <span className="hidden w-20 shrink-0 text-right text-meta text-muted-foreground md:block">{edited(pkg.updatedAt, now)}</span>
      </Link>
    </li>
  );
}

// ---------- Fresh ideas ----------

function FreshIdeas({ ideas, asks }: { ideas: PackageSummary[]; asks: ContentAsk[] }) {
  const router = useRouter();
  const [gone, setGone] = useState<Set<string>>(new Set());
  const [waiting, setWaiting] = useState(asks.some((a) => a.about === "ideas"));
  const shown = ideas.filter((i) => !gone.has(i.id));
  const hide = (id: string) => setGone((g) => new Set(g).add(id));
  const unhide = (id: string) =>
    setGone((g) => {
      const n = new Set(g);
      n.delete(id);
      return n;
    });

  function save(p: PackageSummary) {
    hide(p.id);
    void inBackground(() => op("update_package", { id: p.id, stage: "saved" }), {
      then: () => showToast("Saved to Packages"),
      failed: () => unhide(p.id),
      failure: "Couldn't save it.",
    });
  }
  function turnDown(p: PackageSummary) {
    hide(p.id);
    void inBackground(() => op("turn_down_idea", { id: p.id }), {
      then: () =>
        showToast("Turned down", async () => {
          await op("turn_down_idea", { id: p.id, undo: true });
          unhide(p.id);
        }),
      failed: () => unhide(p.id),
      failure: "Couldn't turn it down.",
    });
  }
  function more() {
    setWaiting(true);
    void inBackground(() => op("ask_claude_for_content", { about: "ideas" }), { failed: () => setWaiting(false), failure: "Couldn't ask Claude." });
  }

  return (
    <div className="flex flex-col gap-5">
      <div className="flex items-center gap-3">
        {waiting ? (
          <Waiting />
        ) : (
          <Button variant="outline" size="sm" onClick={more} className="h-11 md:h-9">
            <Sparkles aria-hidden />
            More ideas
          </Button>
        )}
      </div>
      {shown.length === 0 ? (
        <Card className="px-6 py-10 text-center text-control text-muted-foreground">No fresh ideas right now.</Card>
      ) : (
        <ul className="grid gap-x-5 gap-y-7 sm:grid-cols-2 lg:grid-cols-3">
          {shown.map((p) => (
            <li key={p.id} className="flex flex-col gap-2.5">
              <Link href={`/content/${p.id}`} className="group flex flex-col gap-2.5">
                <Thumb text={p.thumbnail?.text ?? p.title} tone={p.thumbnail?.tone ?? "dark"} size="md" className="group-hover:ring-2 group-hover:ring-ink" />
                <span className="text-body leading-snug font-medium text-ink">{p.title}</span>
              </Link>
              {(p.source || p.why) && (
                <span className="text-meta text-muted-foreground">
                  {p.source}
                  {p.source && p.why && " · "}
                  {p.why}
                </span>
              )}
              <div className="flex gap-2">
                <Button size="sm" onClick={() => save(p)} className="h-11 md:h-9">
                  <Bookmark aria-hidden />
                  Save
                </Button>
                <Button variant="ghost" size="sm" onClick={() => turnDown(p)} className="h-11 md:h-9">
                  Not for me
                </Button>
              </div>
            </li>
          ))}
        </ul>
      )}
      {gone.size > 0 && shown.length === 0 && (
        <button type="button" className="self-start text-meta text-muted-foreground underline" onClick={() => router.push("/content")}>
          See your packages
        </button>
      )}
    </div>
  );
}

// ---------- Radar ----------

function Radar({ stories, asks, now }: { stories: RadarStory[]; asks: ContentAsk[]; now: number }) {
  const router = useRouter();
  const [gone, setGone] = useState<Set<string>>(new Set());
  const [cat, setCat] = useState("All");
  const [openId, setOpenId] = useState<string | null>(null);
  const [waiting, setWaiting] = useState(asks.some((a) => a.about === "radar"));
  const live = stories.filter((s) => !gone.has(s.id));
  const cats = ["All", ...new Set(live.map((s) => s.category).filter(Boolean))];
  const shown = live.filter((s) => cat === "All" || s.category === cat);
  const open = shown.find((s) => s.id === openId) ?? null;
  // Computers always show a story beside the list.
  const reading = open ?? shown[0] ?? null;

  function pack(s: RadarStory) {
    if (s.packageId) return router.push(`/content/${s.packageId}`);
    void inBackground(() => op("package_radar_story", { id: s.id }), {
      then: (pkg) => router.push(`/content/${pkg.id}`),
      failure: "Couldn't make the package.",
    });
  }
  function dismiss(s: RadarStory) {
    setGone((g) => new Set(g).add(s.id));
    setOpenId(null);
    void op("dismiss_radar_story", { id: s.id }).then(() =>
      showToast("Taken off Radar", async () => {
        await op("dismiss_radar_story", { id: s.id, undo: true });
        setGone((g) => {
          const n = new Set(g);
          n.delete(s.id);
          return n;
        });
      }),
    );
  }
  function more() {
    setWaiting(true);
    void inBackground(() => op("ask_claude_for_content", { about: "radar" }), { failed: () => setWaiting(false), failure: "Couldn't ask Claude." });
  }

  const askMore = waiting ? (
    <Waiting />
  ) : (
    <Button variant="outline" size="sm" onClick={more} className="h-11 md:h-9">
      <Sparkles aria-hidden />
      More stories
    </Button>
  );

  if (!live.length)
    return (
      <div className="flex flex-col items-start gap-4">
        <Card className="w-full px-6 py-10 text-center text-control text-muted-foreground">Nothing on Radar yet.</Card>
        {askMore}
      </div>
    );

  return (
    <div className="flex flex-col gap-4">
      <div className="-mx-5 flex gap-1.5 overflow-x-auto px-5 md:mx-0 md:flex-wrap md:px-0">
        {cats.map((c) => (
          <button
            key={c}
            type="button"
            onClick={() => setCat(c)}
            aria-pressed={cat === c}
            className={cn(
              "inline-flex h-9 shrink-0 items-center rounded-lg px-3 text-meta whitespace-nowrap md:h-8",
              cat === c ? "bg-ink font-medium text-background" : "border bg-card text-muted-foreground hover:bg-muted",
            )}
          >
            {c}
          </button>
        ))}
        <span className="grow" />
        <span className="hidden md:block">{askMore}</span>
      </div>
      <Card className="flex md:min-h-[640px]">
        <ul className="w-full shrink-0 md:w-[380px] md:border-r">
          {shown.map((s, i) => (
            <li key={s.id} className={cn(i > 0 && "border-t")}>
              <button
                type="button"
                onClick={() => setOpenId(s.id)}
                className={cn("press-tint flex w-full flex-col gap-1 px-4 py-3.5 text-left", reading?.id === s.id && "md:bg-muted")}
              >
                <span className="flex gap-2 text-meta text-muted-foreground">
                  <span className="grow">{s.category}</span>
                  <span>{edited(s.storyAt, now)}</span>
                </span>
                <span className="text-control leading-snug font-medium text-ink">{s.headline}</span>
                {s.packageId && <span className="tag self-start">Packaged</span>}
              </button>
            </li>
          ))}
        </ul>
        {reading && (
          <div className="hidden min-w-0 grow md:block">
            <Story story={reading} now={now} onPack={() => pack(reading)} onDismiss={() => dismiss(reading)} />
          </div>
        )}
      </Card>
      <span className="md:hidden">{askMore}</span>
      {/* Phones read a story full screen, like a sheet. */}
      {open && (
        <Dialog label={open.headline} onClose={() => setOpenId(null)} className="md:hidden">
          <div className="flex justify-end px-2 pt-2">
            <button type="button" onClick={() => setOpenId(null)} aria-label="Close" className="flex size-11 items-center justify-center rounded-lg text-icon">
              <X className="size-5" aria-hidden />
            </button>
          </div>
          <Story story={open} now={now} onPack={() => pack(open)} onDismiss={() => dismiss(open)} />
        </Dialog>
      )}
    </div>
  );
}

function Story({ story, now, onPack, onDismiss }: { story: RadarStory; now: number; onPack: () => void; onDismiss: () => void }) {
  return (
    <article className="flex max-w-[680px] flex-col gap-4 px-5 pt-2 pb-8 md:px-10 md:py-8">
      <div className="text-meta text-muted-foreground">
        {story.category} · {edited(story.storyAt, now)}
      </div>
      <h2 className="text-section leading-tight font-medium tracking-[-0.04em] text-ink md:text-[30px]">{story.headline}</h2>
      {story.summary.split(/\n\s*\n/).map((p, i) => (
        <p key={i} className="text-body leading-relaxed text-foreground">
          {p}
        </p>
      ))}
      {story.why && (
        <div className="rounded-xl bg-muted px-4 py-3 text-preview leading-relaxed text-foreground">
          <span className="font-medium text-ink">Why it matters: </span>
          {story.why}
        </div>
      )}
      {story.links.length > 0 && (
        <ul>
          {story.links.map((l) => (
            <li key={l.url} className="border-t">
              <a href={l.url} target="_blank" rel="noreferrer" className="flex min-h-11 items-center gap-3 py-2 text-preview text-foreground hover:text-ink">
                <span className="grow">{l.title}</span>
                {l.site && <span className="text-meta text-muted-foreground">{l.site}</span>}
                <ArrowUpRight className="size-3.5 text-icon" aria-hidden />
              </a>
            </li>
          ))}
        </ul>
      )}
      <div className="flex gap-2">
        <Button size="sm" onClick={onPack} className="h-11 md:h-9">
          <Sparkles aria-hidden />
          {story.packageId ? "Open its package" : "Package this"}
        </Button>
        {!story.packageId && (
          <Button variant="ghost" size="sm" onClick={onDismiss} className="h-11 md:h-9">
            Not for me
          </Button>
        )}
      </div>
    </article>
  );
}
