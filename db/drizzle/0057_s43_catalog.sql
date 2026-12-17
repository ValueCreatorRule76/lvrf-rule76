ALTER TYPE "public"."governance_act" ADD VALUE 'propose';--> statement-breakpoint
ALTER TYPE "public"."governance_act" ADD VALUE 'record_source';--> statement-breakpoint
ALTER TYPE "public"."research_result_kind" ADD VALUE 'offering';--> statement-breakpoint
ALTER TABLE "research_prompts" DROP CONSTRAINT "research_prompts_subject_shape";--> statement-breakpoint
ALTER TABLE "research_results" DROP CONSTRAINT "research_results_kind_shape";--> statement-breakpoint
ALTER TABLE "research_results" DROP CONSTRAINT "research_results_found_shape";--> statement-breakpoint
ALTER TABLE "research_results" DROP CONSTRAINT "research_results_accepted_has_record";--> statement-breakpoint
ALTER TABLE "offering_capabilities" DROP CONSTRAINT "offering_capabilities_offering_id_offerings_id_fk";
--> statement-breakpoint
DROP INDEX "offerings_tenant_key_unique";--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "citation" text;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "source_class" text;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "status" text DEFAULT 'draft' NOT NULL;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "approved_by_person_id" uuid;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "approved_at" timestamp with time zone;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "retired_by_person_id" uuid;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "retired_at" timestamp with time zone;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD COLUMN "retirement_reason" text;--> statement-breakpoint
ALTER TABLE "offerings" ADD COLUMN "supersedes_id" uuid;--> statement-breakpoint
ALTER TABLE "offerings" ADD COLUMN "ratified_by_person_id" uuid;--> statement-breakpoint
ALTER TABLE "offerings" ADD COLUMN "ratified_at" timestamp with time zone;--> statement-breakpoint
ALTER TABLE "offerings" ADD COLUMN "retired_by_person_id" uuid;--> statement-breakpoint
ALTER TABLE "offerings" ADD COLUMN "retirement_reason" text;--> statement-breakpoint
ALTER TABLE "research_results" ADD COLUMN "offering_id" uuid;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_approved_by_person_id_persons_id_fk" FOREIGN KEY ("approved_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_retired_by_person_id_persons_id_fk" FOREIGN KEY ("retired_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "offering_capabilities" ADD CONSTRAINT "offering_capabilities_offering_id_offerings_id_fk" FOREIGN KEY ("offering_id") REFERENCES "public"."offerings"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "offerings" ADD CONSTRAINT "offerings_supersedes_id_offerings_id_fk" FOREIGN KEY ("supersedes_id") REFERENCES "public"."offerings"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "offerings" ADD CONSTRAINT "offerings_ratified_by_person_id_persons_id_fk" FOREIGN KEY ("ratified_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "offerings" ADD CONSTRAINT "offerings_retired_by_person_id_persons_id_fk" FOREIGN KEY ("retired_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "research_results" ADD CONSTRAINT "research_results_offering_id_offerings_id_fk" FOREIGN KEY ("offering_id") REFERENCES "public"."offerings"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
CREATE UNIQUE INDEX "offerings_one_pending_version" ON "offerings" USING btree ("supersedes_id") WHERE "offerings"."deleted_at" IS NULL AND "offerings"."status" IN ('draft', 'proposed');--> statement-breakpoint
CREATE INDEX "offerings_supersedes_idx" ON "offerings" USING btree ("supersedes_id");--> statement-breakpoint
CREATE UNIQUE INDEX "offerings_tenant_key_unique" ON "offerings" USING btree ("tenant_id","offering_key") WHERE "offerings"."deleted_at" IS NULL AND "offerings"."superseded_by_id" IS NULL AND ("offerings"."supersedes_id" IS NULL OR "offerings"."status" NOT IN ('draft', 'proposed'));--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_status_known" CHECK ("capability_industry_measures"."status" IN ('draft', 'approved', 'retired'));--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_source_class_known" CHECK ("capability_industry_measures"."source_class" IS NULL OR "capability_industry_measures"."source_class" IN ('published_catalog', 'sow_material'));--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_approved_has_source" CHECK ("capability_industry_measures"."approved_by_person_id" IS NULL
        OR ("capability_industry_measures"."source_class" IS NOT NULL AND coalesce(char_length(btrim("capability_industry_measures"."citation")), 0) >= 12));--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_approval_marks" CHECK ((("capability_industry_measures"."approved_by_person_id" IS NULL) = ("capability_industry_measures"."approved_at" IS NULL))
        AND ("capability_industry_measures"."status" <> 'approved' OR "capability_industry_measures"."approved_by_person_id" IS NOT NULL)
        AND ("capability_industry_measures"."status" <> 'draft' OR "capability_industry_measures"."approved_by_person_id" IS NULL));--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_retirement_is_complete" CHECK (("capability_industry_measures"."status" <> 'retired' AND "capability_industry_measures"."retired_by_person_id" IS NULL AND "capability_industry_measures"."retired_at" IS NULL AND "capability_industry_measures"."retirement_reason" IS NULL)
        OR ("capability_industry_measures"."status" = 'retired' AND "capability_industry_measures"."retired_by_person_id" IS NOT NULL AND "capability_industry_measures"."retired_at" IS NOT NULL
            AND coalesce(char_length(btrim("capability_industry_measures"."retirement_reason")), 0) >= 12));--> statement-breakpoint
ALTER TABLE "capability_industry_measures" ADD CONSTRAINT "capability_industry_measures_no_figure" CHECK ("capability_industry_measures"."status" <> 'approved' OR "capability_industry_measures"."claim" !~* '[0-9][0-9.,]*[[:space:]]*(%|percent|per cent|pct)|[$£€¥][[:space:]]*[0-9]|[0-9][0-9.,]*[[:space:]]*((thousand|million|billion|bn|k|m)[[:space:]]*)?(usd|eur|gbp|dollars|euros)([^a-z]|$)');--> statement-breakpoint
ALTER TABLE "offerings" ADD CONSTRAINT "offerings_source_class_known" CHECK (
    NOT jsonb_path_exists("offerings"."source_refs", '$[*] ? (exists(@.class) && !(
        (@.class == "published_catalog" && @.url.type() == "string" && @.url starts with "https://"
          && @.retrieved_at.type() == "string" && @.retrieved_at like_regex "^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
     || (@.class == "sow_material" && @.document.type() == "string" && @.document like_regex "[^ ]{3,}"
          && @.dated.type() == "string" && @.dated like_regex "^[0-9]{4}-[0-9]{2}-[0-9]{2}$")))')
  );--> statement-breakpoint
ALTER TABLE "offerings" ADD CONSTRAINT "offerings_ratified_has_source" CHECK (
    "offerings"."ratified_by_person_id" IS NULL
    OR jsonb_path_exists("offerings"."source_refs", '$[*] ? (@.class == "published_catalog" || @.class == "sow_material")')
  );--> statement-breakpoint
ALTER TABLE "offerings" ADD CONSTRAINT "offerings_status_requires_marks" CHECK (
    (("offerings"."ratified_by_person_id" IS NULL) = ("offerings"."ratified_at" IS NULL))
    AND ("offerings"."status" NOT IN ('ratified', 'active', 'superseded') OR "offerings"."ratified_by_person_id" IS NOT NULL)
    AND ("offerings"."status" NOT IN ('draft', 'proposed', 'rejected') OR "offerings"."ratified_by_person_id" IS NULL)
    AND ("offerings"."status" <> 'superseded' OR "offerings"."superseded_by_id" IS NOT NULL)
  );--> statement-breakpoint
ALTER TABLE "offerings" ADD CONSTRAINT "offerings_retirement_is_complete" CHECK (
    ("offerings"."deleted_at" IS NULL AND "offerings"."retired_by_person_id" IS NULL AND "offerings"."retirement_reason" IS NULL AND "offerings"."status" <> 'retired')
    OR ("offerings"."deleted_at" IS NOT NULL AND "offerings"."retired_by_person_id" IS NOT NULL
        AND coalesce(char_length(btrim("offerings"."retirement_reason")), 0) >= 12 AND "offerings"."status" = 'retired')
  );--> statement-breakpoint
ALTER TABLE "research_prompts" ADD CONSTRAINT "research_prompts_subject_shape" CHECK (("research_prompts"."result_kind"::text = 'industry_measure' AND "research_prompts"."industry_id" IS NOT NULL AND "research_prompts"."institution_id" IS NULL AND "research_prompts"."phase" IS NULL)
        OR ("research_prompts"."result_kind"::text = 'institution_fact' AND "research_prompts"."institution_id" IS NOT NULL AND "research_prompts"."industry_id" IS NULL AND "research_prompts"."phase" IS NOT NULL
            AND (("research_prompts"."phase" = 'facts') = ("research_prompts"."entity_id" IS NOT NULL)))
        OR ("research_prompts"."result_kind"::text = 'offering' AND "research_prompts"."industry_id" IS NULL AND "research_prompts"."institution_id" IS NULL AND "research_prompts"."phase" IS NULL
            AND "research_prompts"."entity_id" IS NULL));--> statement-breakpoint
ALTER TABLE "research_results" ADD CONSTRAINT "research_results_kind_shape" CHECK (("research_results"."result_kind" = 'metric_value'
           AND "research_results"."institution_id" IS NOT NULL
           AND "research_results"."industry_id" IS NULL)
        OR ("research_results"."result_kind" = 'industry_measure'
           AND "research_results"."industry_id" IS NOT NULL
           AND "research_results"."institution_id" IS NULL
           AND "research_results"."business_metric_id" IS NULL)
        OR ("research_results"."result_kind"::text = 'institution_fact'
           AND "research_results"."institution_id" IS NOT NULL
           AND "research_results"."industry_id" IS NULL
           AND "research_results"."business_metric_id" IS NULL
           AND "research_results"."industry_measures_id" IS NULL)
        OR ("research_results"."result_kind"::text = 'offering'
           AND "research_results"."institution_id" IS NULL
           AND "research_results"."industry_id" IS NULL
           AND "research_results"."business_metric_id" IS NULL
           AND "research_results"."industry_measures_id" IS NULL));--> statement-breakpoint
ALTER TABLE "research_results" ADD CONSTRAINT "research_results_found_shape" CHECK (("research_results"."found" = false AND "research_results"."not_found_reason" IS NOT NULL)
        OR ("research_results"."found" = true AND "research_results"."result_kind" = 'metric_value'
              AND "research_results"."value" IS NOT NULL AND "research_results"."citation" IS NOT NULL)
        OR ("research_results"."found" = true AND "research_results"."result_kind" = 'industry_measure'
              AND "research_results"."value" IS NULL AND "research_results"."citation" IS NULL)
        OR ("research_results"."found" = true AND "research_results"."result_kind"::text = 'institution_fact'
              AND "research_results"."value" IS NULL AND "research_results"."citation" IS NULL)
        OR ("research_results"."found" = true AND "research_results"."result_kind"::text = 'offering'
              AND "research_results"."value" IS NULL AND "research_results"."citation" IS NULL));--> statement-breakpoint
ALTER TABLE "research_results" ADD CONSTRAINT "research_results_accepted_has_record" CHECK ("research_results"."review_state" <> 'accepted'
        OR ("research_results"."result_kind" = 'metric_value'
              AND "research_results"."evidence_id" IS NOT NULL AND "research_results"."industry_measures_id" IS NULL)
        OR ("research_results"."result_kind" = 'industry_measure'
              AND "research_results"."industry_measures_id" IS NOT NULL AND "research_results"."evidence_id" IS NULL)
        OR ("research_results"."result_kind"::text = 'institution_fact' AND "research_results"."found" = false
              AND "research_results"."evidence_id" IS NULL AND "research_results"."institution_fact_id" IS NULL AND "research_results"."institution_entity_id" IS NULL)
        OR ("research_results"."result_kind"::text = 'institution_fact' AND "research_results"."found" = true AND "research_results"."evidence_id" IS NOT NULL
              AND (("research_results"."institution_fact_id" IS NOT NULL) <> ("research_results"."institution_entity_id" IS NOT NULL)))
        OR ("research_results"."result_kind"::text = 'offering' AND "research_results"."offering_id" IS NOT NULL
              AND "research_results"."evidence_id" IS NULL AND "research_results"."industry_measures_id" IS NULL));