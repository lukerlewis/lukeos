"use client";

import { Lock, LockOpen, Sparkles, X } from "lucide-react";
import { useState } from "react";
import { Button } from "@/components/ui/button";
import type { ContentAsk } from "@/core/content";
import { op } from "@/lib/ops-client";
import { cn } from "@/lib/utils";

export type Tone = "dark" | "mid" | "light";

const tones: Record<Tone, string> = {
  dark: "bg-[#121212] text-white",
  mid: "bg-[#636363] text-white",
  light: "bg-[#f2f2f2] text-[#121212] ring-1 ring-inset ring-black/10",
};

/** A thumbnail idea: a few words on a plain tile, like a video thumbnail. Always 16:9. */
export function Thumb({ text, tone = "dark", size = "md", className }: { text: string; tone?: Tone; size?: "xs" | "sm" | "md" | "lg"; className?: string }) {
  return (
    <div
      className={cn(
        "flex aspect-video w-full flex-col justify-end overflow-hidden leading-[1.02] font-medium tracking-[-0.04em] whitespace-pre-line",
        tones[tone],
        size === "xs" && "rounded-[5px] p-1 text-[7px]",
        size === "sm" && "rounded-lg p-2 text-[13px] leading-[1.1]",
        size === "md" && "rounded-[10px] p-3.5 text-[26px]",
        size === "lg" && "rounded-xl p-6 text-[48px]",
        className,
      )}
    >
      {text}
    </div>
  );
}

/** Three small dots: packaging, draft, formats. */
export function ProgressDots({ progress }: { progress: { packaging: boolean; draft: boolean; formats: boolean } }) {
  const steps = [
    ["Packaging", progress.packaging],
    ["Draft", progress.draft],
    ["Formats", progress.formats],
  ] as const;
  return (
    <span className="inline-flex gap-1" aria-label={steps.map(([n, on]) => `${n} ${on ? "done" : "not done"}`).join(", ")}>
      {steps.map(([n, on]) => (
        <span key={n} className={cn("size-[7px] rounded-full", on ? "bg-ink" : "bg-stroke")} />
      ))}
    </span>
  );
}

export function NewTag() {
  return <span className="inline-flex h-5 shrink-0 items-center rounded-full bg-ink px-1.5 text-[11px] font-medium text-background">New</span>;
}

/** The lock on an idea: locked ones stay when Claude makes more. */
export function LockButton({ locked, onToggle, label, className }: { locked: boolean; onToggle: () => void; label?: boolean; className?: string }) {
  return (
    <button
      type="button"
      onClick={(e) => {
        e.stopPropagation();
        onToggle();
      }}
      aria-pressed={locked}
      aria-label={locked ? "Unlock" : "Lock so it stays"}
      title={locked ? "Unlock" : "Lock so it stays"}
      className={cn(
        "inline-flex h-7 shrink-0 items-center justify-center gap-1 rounded-[8px] text-tag font-medium",
        label ? "px-2" : "w-7",
        locked ? "bg-ink text-background" : "bg-card text-subtle-foreground ring-1 ring-stroke hover:text-ink",
        className,
      )}
    >
      {locked ? <Lock className="size-3.5" aria-hidden /> : <LockOpen className="size-3.5" aria-hidden />}
      {label && (locked ? "Locked" : "Lock")}
    </button>
  );
}

const waitLine = "Waiting for Claude's next check-in";

/** Luke's asks and Claude's answers, oldest first, with Cancel on the ones still waiting. */
export function AskThread({ asks, onCancelled }: { asks: ContentAsk[]; onCancelled?: (id: string) => void }) {
  if (!asks.length) return null;
  return (
    <ul className="flex flex-col gap-3">
      {[...asks].reverse().map((a) => (
        <li key={a.id} className="flex flex-col gap-1.5">
          <div className="self-end rounded-xl bg-muted px-3 py-2 text-preview text-foreground">{a.text || askLabel(a)}</div>
          {a.status === "done" ? (
            <div className="flex gap-2 text-preview text-foreground">
              <Sparkles className="mt-1 size-3.5 shrink-0 text-icon" aria-hidden />
              <span>{a.reply}</span>
            </div>
          ) : (
            <div className="flex items-center gap-2 text-meta text-muted-foreground">
              <span className="size-1.5 animate-pulse rounded-full bg-icon" aria-hidden />
              {waitLine}
              {onCancelled && (
                <button
                  type="button"
                  className="ml-1 underline-offset-2 hover:text-ink hover:underline"
                  onClick={() => void op("cancel_content_ask", { askId: a.id }).then(() => onCancelled(a.id))}
                >
                  Cancel
                </button>
              )}
            </div>
          )}
        </li>
      ))}
    </ul>
  );
}

export function askLabel(a: Pick<ContentAsk, "about">) {
  return (
    {
      ideas: "More ideas",
      package: "Package this",
      thumbnails: "More thumbnails",
      titles: "More titles",
      outlines: "More outlines",
      draft: "Write a draft",
      format: "Write this format",
      radar: "More stories",
    } as const
  )[a.about];
}

/** A one line "ask Claude" box: what Luke types is sent as the ask. */
export function AskBox({
  placeholder,
  onSend,
  button = "Ask Claude",
  className,
}: {
  placeholder: string;
  onSend: (text: string) => Promise<void>;
  button?: string;
  className?: string;
}) {
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  async function send() {
    setBusy(true);
    try {
      await onSend(text.trim());
      setText("");
    } finally {
      setBusy(false);
    }
  }
  return (
    <form
      className={cn("flex items-center gap-2", className)}
      onSubmit={(e) => {
        e.preventDefault();
        void send();
      }}
    >
      <input
        value={text}
        onChange={(e) => setText(e.target.value)}
        placeholder={placeholder}
        aria-label={placeholder}
        className="h-11 min-w-0 grow rounded-lg border bg-[var(--surface-input)] px-3 text-control outline-none placeholder:text-muted-foreground focus:border-ink md:h-10 md:text-preview"
      />
      <Button type="submit" variant="outline" size="sm" disabled={busy} className="h-11 md:h-10">
        <Sparkles aria-hidden />
        {button}
      </Button>
    </form>
  );
}

export function Waiting({ text = waitLine, className }: { text?: string; className?: string }) {
  return (
    <span className={cn("inline-flex items-center gap-2 text-meta text-muted-foreground", className)}>
      <span className="size-1.5 animate-pulse rounded-full bg-icon" aria-hidden />
      {text}
    </span>
  );
}

export function CloseIcon() {
  return <X className="size-4" aria-hidden />;
}

/** "2h ago", "Yesterday", "Mon", "Nov 3". */
export function edited(at: Date | string, now = Date.now()) {
  const t = new Date(at).getTime();
  const mins = Math.round((now - t) / 60000);
  if (mins < 1) return "Just now";
  if (mins < 60) return `${mins}m ago`;
  const hours = Math.round(mins / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.round(hours / 24);
  if (days === 1) return "Yesterday";
  if (days < 7) return new Date(t).toLocaleDateString("en-US", { weekday: "short" });
  return new Date(t).toLocaleDateString("en-US", { month: "short", day: "numeric" });
}
