CREATE TABLE "pack_basis_note_corrections" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"tenant_id" uuid NOT NULL,
	"institution_id" uuid NOT NULL,
	"business_metric_id" uuid NOT NULL,
	"note_evidence_id" uuid NOT NULL,
	"corrects_id" uuid,
	"note" text NOT NULL,
	"reason" text NOT NULL,
	"corrected_by_person_id" uuid NOT NULL,
	"corrected_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "pack_basis_note_corrections_note_stated" CHECK (coalesce(char_length(btrim("pack_basis_note_corrections"."note")), 0) > 0),
	CONSTRAINT "pack_basis_note_corrections_reason_stated" CHECK (coalesce(char_length(btrim("pack_basis_note_corrections"."reason")), 0) >= 12)
);
--> statement-breakpoint
CREATE TABLE "research_result_note_corrections" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"tenant_id" uuid NOT NULL,
	"research_result_id" uuid NOT NULL,
	"corrects_id" uuid,
	"note" text NOT NULL,
	"replaces_note" text NOT NULL,
	"reason" text NOT NULL,
	"corrected_by_person_id" uuid NOT NULL,
	"corrected_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "research_result_note_corrections_note_stated" CHECK (coalesce(char_length(btrim("research_result_note_corrections"."note")), 0) > 0),
	CONSTRAINT "research_result_note_corrections_reason_stated" CHECK (coalesce(char_length(btrim("research_result_note_corrections"."reason")), 0) >= 12)
);
--> statement-breakpoint
CREATE TABLE "story_print_requests" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"tenant_id" uuid NOT NULL,
	"story_record_id" uuid NOT NULL,
	"payload_hash" text NOT NULL,
	"form" text NOT NULL,
	"requested_by_person_id" uuid NOT NULL,
	"requested_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "story_print_requests_form_known" CHECK (coalesce("story_print_requests"."form" IN ('onepage', 'full'), false))
);
--> statement-breakpoint
ALTER TABLE "institution_facts" ADD COLUMN "retired_by_person_id" uuid;--> statement-breakpoint
ALTER TABLE "institution_facts" ADD COLUMN "retirement_reason" text;--> statement-breakpoint
ALTER TABLE "pack_basis_note_corrections" ADD CONSTRAINT "pack_basis_note_corrections_tenant_id_tenants_id_fk" FOREIGN KEY ("tenant_id") REFERENCES "public"."tenants"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "pack_basis_note_corrections" ADD CONSTRAINT "pack_basis_note_corrections_institution_id_institutions_id_fk" FOREIGN KEY ("institution_id") REFERENCES "public"."institutions"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "pack_basis_note_corrections" ADD CONSTRAINT "pack_basis_note_corrections_business_metric_id_business_metrics_id_fk" FOREIGN KEY ("business_metric_id") REFERENCES "public"."business_metrics"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "pack_basis_note_corrections" ADD CONSTRAINT "pack_basis_note_corrections_note_evidence_id_evidence_id_fk" FOREIGN KEY ("note_evidence_id") REFERENCES "public"."evidence"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "pack_basis_note_corrections" ADD CONSTRAINT "pack_basis_note_corrections_corrects_id_pack_basis_note_corrections_id_fk" FOREIGN KEY ("corrects_id") REFERENCES "public"."pack_basis_note_corrections"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "pack_basis_note_corrections" ADD CONSTRAINT "pack_basis_note_corrections_corrected_by_person_id_persons_id_fk" FOREIGN KEY ("corrected_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "research_result_note_corrections" ADD CONSTRAINT "research_result_note_corrections_tenant_id_tenants_id_fk" FOREIGN KEY ("tenant_id") REFERENCES "public"."tenants"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "research_result_note_corrections" ADD CONSTRAINT "research_result_note_corrections_research_result_id_research_results_id_fk" FOREIGN KEY ("research_result_id") REFERENCES "public"."research_results"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "research_result_note_corrections" ADD CONSTRAINT "research_result_note_corrections_corrects_id_research_result_note_corrections_id_fk" FOREIGN KEY ("corrects_id") REFERENCES "public"."research_result_note_corrections"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "research_result_note_corrections" ADD CONSTRAINT "research_result_note_corrections_corrected_by_person_id_persons_id_fk" FOREIGN KEY ("corrected_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "story_print_requests" ADD CONSTRAINT "story_print_requests_tenant_id_tenants_id_fk" FOREIGN KEY ("tenant_id") REFERENCES "public"."tenants"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "story_print_requests" ADD CONSTRAINT "story_print_requests_story_record_id_story_records_id_fk" FOREIGN KEY ("story_record_id") REFERENCES "public"."story_records"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "story_print_requests" ADD CONSTRAINT "story_print_requests_requested_by_person_id_persons_id_fk" FOREIGN KEY ("requested_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
CREATE UNIQUE INDEX "pack_basis_note_corrections_first" ON "pack_basis_note_corrections" USING btree ("business_metric_id") WHERE "pack_basis_note_corrections"."corrects_id" IS NULL;--> statement-breakpoint
CREATE UNIQUE INDEX "pack_basis_note_corrections_once" ON "pack_basis_note_corrections" USING btree ("corrects_id") WHERE "pack_basis_note_corrections"."corrects_id" IS NOT NULL;--> statement-breakpoint
CREATE INDEX "pack_basis_note_corrections_metric_idx" ON "pack_basis_note_corrections" USING btree ("business_metric_id");--> statement-breakpoint
CREATE UNIQUE INDEX "research_result_note_corrections_first" ON "research_result_note_corrections" USING btree ("research_result_id") WHERE "research_result_note_corrections"."corrects_id" IS NULL;--> statement-breakpoint
CREATE UNIQUE INDEX "research_result_note_corrections_once" ON "research_result_note_corrections" USING btree ("corrects_id") WHERE "research_result_note_corrections"."corrects_id" IS NOT NULL;--> statement-breakpoint
CREATE INDEX "research_result_note_corrections_result_idx" ON "research_result_note_corrections" USING btree ("research_result_id");--> statement-breakpoint
CREATE INDEX "story_print_requests_story_idx" ON "story_print_requests" USING btree ("story_record_id");--> statement-breakpoint
ALTER TABLE "institution_facts" ADD CONSTRAINT "institution_facts_retired_by_person_id_persons_id_fk" FOREIGN KEY ("retired_by_person_id") REFERENCES "public"."persons"("id") ON DELETE restrict ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "assessments" ADD CONSTRAINT "assessments_retired_with_status" CHECK (("assessments"."deleted_at" IS NULL) = ("assessments"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "business_metrics" ADD CONSTRAINT "business_metrics_retired_with_status" CHECK (("business_metrics"."deleted_at" IS NULL) = ("business_metrics"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "capabilities" ADD CONSTRAINT "capabilities_retired_with_status" CHECK (("capabilities"."deleted_at" IS NULL) = ("capabilities"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "engagements" ADD CONSTRAINT "engagements_retired_with_status" CHECK (("engagements"."deleted_at" IS NULL) = ("engagements"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "heartbeats" ADD CONSTRAINT "heartbeats_retired_with_status" CHECK (("heartbeats"."deleted_at" IS NULL) = ("heartbeats"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "institution_entities" ADD CONSTRAINT "institution_entities_retired_with_status" CHECK (("institution_entities"."deleted_at" IS NULL) = ("institution_entities"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "institution_facts" ADD CONSTRAINT "institution_facts_retired_with_status" CHECK (("institution_facts"."deleted_at" IS NULL) = ("institution_facts"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "institution_facts" ADD CONSTRAINT "institution_facts_retirement_is_complete" CHECK (("institution_facts"."deleted_at" IS NULL AND "institution_facts"."retired_by_person_id" IS NULL AND "institution_facts"."retirement_reason" IS NULL AND "institution_facts"."status" IS DISTINCT FROM 'retired')
        OR ("institution_facts"."deleted_at" IS NOT NULL AND "institution_facts"."status" IS NOT DISTINCT FROM 'retired' AND "institution_facts"."retired_by_person_id" IS NOT NULL
            AND coalesce(char_length(btrim("institution_facts"."retirement_reason")), 0) >= 12));--> statement-breakpoint
ALTER TABLE "institutions" ADD CONSTRAINT "institutions_retired_with_status" CHECK (("institutions"."deleted_at" IS NULL) = ("institutions"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "persons" ADD CONSTRAINT "persons_retired_with_status" CHECK (("persons"."deleted_at" IS NULL) = ("persons"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "reflections" ADD CONSTRAINT "reflections_retired_with_status" CHECK (("reflections"."deleted_at" IS NULL) = ("reflections"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "stewardship_returns" ADD CONSTRAINT "stewardship_returns_retired_with_status" CHECK (("stewardship_returns"."deleted_at" IS NULL) = ("stewardship_returns"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "tenants" ADD CONSTRAINT "tenants_retired_with_status" CHECK (("tenants"."deleted_at" IS NULL) = ("tenants"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "value_outcomes" ADD CONSTRAINT "value_outcomes_retired_with_status" CHECK (("value_outcomes"."deleted_at" IS NULL) = ("value_outcomes"."status" IS DISTINCT FROM 'retired'));--> statement-breakpoint
ALTER TABLE "value_runs" ADD CONSTRAINT "value_runs_retired_with_status" CHECK (("value_runs"."deleted_at" IS NULL) = ("value_runs"."status" IS DISTINCT FROM 'retired'));