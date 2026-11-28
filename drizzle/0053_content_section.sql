CREATE TABLE "content_packages" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"title" text NOT NULL,
	"notes" text,
	"stage" text DEFAULT 'saved' NOT NULL,
	"source" text,
	"why" text,
	"thumbnails" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"thumbnail_pick" text,
	"titles" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"outlines" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"drafts" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"formats" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"shown_formats" jsonb DEFAULT '["x_thread","linkedin","short"]'::jsonb NOT NULL,
	"seen_at" timestamp with time zone,
	"rejected_at" timestamp with time zone,
	"reject_reason" text,
	"from_card_id" uuid,
	"created_by_kind" text DEFAULT 'user' NOT NULL,
	"created_by_name" text,
	"created_by_routine" text,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"deleted_at" timestamp with time zone
);
--> statement-breakpoint
CREATE TABLE "content_requests" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"package_id" uuid,
	"about" text NOT NULL,
	"target" text,
	"text" text DEFAULT '' NOT NULL,
	"status" text DEFAULT 'open' NOT NULL,
	"reply" text,
	"done_at" timestamp with time zone,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "radar_stories" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"category" text DEFAULT '' NOT NULL,
	"headline" text NOT NULL,
	"summary" text DEFAULT '' NOT NULL,
	"why" text DEFAULT '' NOT NULL,
	"links" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"story_at" timestamp with time zone DEFAULT now() NOT NULL,
	"dismissed_at" timestamp with time zone,
	"package_id" uuid,
	"created_by_kind" text DEFAULT 'user' NOT NULL,
	"created_by_name" text,
	"created_by_routine" text,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
ALTER TABLE "content_requests" ADD CONSTRAINT "content_requests_package_id_content_packages_id_fk" FOREIGN KEY ("package_id") REFERENCES "public"."content_packages"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "radar_stories" ADD CONSTRAINT "radar_stories_package_id_content_packages_id_fk" FOREIGN KEY ("package_id") REFERENCES "public"."content_packages"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
CREATE INDEX "content_packages_stage_idx" ON "content_packages" USING btree ("stage");--> statement-breakpoint
CREATE INDEX "content_requests_status_idx" ON "content_requests" USING btree ("status");--> statement-breakpoint
CREATE INDEX "content_requests_package_idx" ON "content_requests" USING btree ("package_id");--> statement-breakpoint
CREATE UNIQUE INDEX "radar_stories_headline_idx" ON "radar_stories" USING btree (lower("headline"));--> statement-breakpoint
CREATE INDEX "radar_stories_at_idx" ON "radar_stories" USING btree ("story_at");--> statement-breakpoint
-- The Content section replaces the Content project's pipeline: copy its cards in once (the cards themselves are left as they were).
INSERT INTO "content_packages" ("title", "notes", "stage", "rejected_at", "reject_reason", "from_card_id", "seen_at", "created_by_kind", "created_by_name", "created_by_routine", "created_at", "updated_at")
SELECT c."title", c."notes",
  CASE lower(trim(coalesce(pc."name", ''))) WHEN 'inbox' THEN 'idea' WHEN 'scheduled' THEN 'ready' WHEN 'published' THEN 'posted' ELSE 'saved' END,
  c."rejected_at", c."reject_reason", c."id", now(), c."created_by_kind", c."created_by_name", c."created_by_routine", c."created_at", c."updated_at"
FROM "cards" c
JOIN "projects" p ON p."id" = c."project_id"
LEFT JOIN "pipeline_columns" pc ON pc."id" = c."column_id"
WHERE lower(p."name") = 'content' AND p."deleted_at" IS NULL AND c."deleted_at" IS NULL;
