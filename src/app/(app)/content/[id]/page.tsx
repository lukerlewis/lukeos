import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PackageView } from "@/components/content/package";
import { getPackage } from "@/core/content";
import { OperationError } from "@/core/define";

const steps = ["packaging", "draft", "formats"] as const;

async function load(id: string) {
  if (!/^[0-9a-f-]{36}$/.test(id)) notFound();
  try {
    return await getPackage(id);
  } catch (err) {
    if (err instanceof OperationError) notFound();
    throw err;
  }
}

export async function generateMetadata({ params }: PageProps<"/content/[id]">): Promise<Metadata> {
  const pkg = await load((await params).id);
  return { title: `${pkg.title} · LukeOS` };
}

/** One content package: packaging, then a draft, then formats. */
export default async function PackagePage({ params, searchParams }: PageProps<"/content/[id]">) {
  const [{ id }, { step: raw }] = await Promise.all([params, searchParams]);
  const pkg = await load(id);
  const step = steps.find((s) => s === raw) ?? (pkg.progress.draft ? "draft" : "packaging");
  return <PackageView key={pkg.id} initial={JSON.parse(JSON.stringify(pkg))} step={step} />;
}
