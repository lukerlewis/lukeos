import type { Metadata } from "next";
import { ContentHome, NewPackageButton } from "@/components/content/home";
import { Page } from "@/components/shell/page";
import { SegmentedLinks } from "@/components/ui/segmented-links";
import { getContent } from "@/core/content";

export const metadata: Metadata = { title: "Content · LukeOS" };

const views = ["packages", "ideas", "radar"] as const;
type View = (typeof views)[number];

/** Where Luke turns ideas into posts and videos: his packages, fresh ideas from Claude, and Radar. */
export default async function ContentPage({ searchParams }: PageProps<"/content">) {
  const { view: raw } = await searchParams;
  const view: View = views.find((v) => v === raw) ?? "packages";
  const content = await getContent();
  const label = { packages: "Packages", ideas: content.ideas.length ? `Ideas ${content.ideas.length}` : "Ideas", radar: "Radar" };
  return (
    <Page title="Content" newTask={false} actions={<NewPackageButton />}>
      <SegmentedLinks
        label="Content"
        className="self-start"
        options={views.map((v) => ({ href: v === "packages" ? "/content" : `/content?view=${v}`, label: label[v], active: v === view }))}
      />
      <ContentHome view={view} content={JSON.parse(JSON.stringify(content))} now={content.now} />
    </Page>
  );
}
