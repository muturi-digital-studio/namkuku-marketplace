
-- Namkuku
-- Migration record: 2026-12-23
-- Purpose: Record transaction, review, listing visibility and audit security hardening.
-- Prerequisite: The original Namkuku schema and transaction tables/functions
-- must already exist. This file documents changes already applied to Supabase.
-- Do NOT execute this against the existing live database.

BEGIN;

-- 1. Add administrator dispute-resolution fields.
ALTER TABLE public.transactions
    ADD COLUMN IF NOT EXISTS dispute_resolution TEXT,
    ADD COLUMN IF NOT EXISTS dispute_resolution_notes TEXT,
    ADD COLUMN IF NOT EXISTS dispute_resolved_by UUID
        REFERENCES public.profiles(id) ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS dispute_resolved_at TIMESTAMPTZ;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'transactions_dispute_resolution_check'
    ) THEN
        ALTER TABLE public.transactions
        ADD CONSTRAINT transactions_dispute_resolution_check
        CHECK (
            dispute_resolution IS NULL
            OR dispute_resolution IN ('resume', 'cancel')
        );
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'transactions_dispute_resolution_fields_check'
    ) THEN
        ALTER TABLE public.transactions
        ADD CONSTRAINT transactions_dispute_resolution_fields_check
        CHECK (
            (
                dispute_resolution IS NULL
                AND dispute_resolution_notes IS NULL
                AND dispute_resolved_by IS NULL
                AND dispute_resolved_at IS NULL
            )
            OR
            (
                dispute_resolution IS NOT NULL
                AND dispute_resolution_notes IS NOT NULL
                AND dispute_resolved_by IS NOT NULL
                AND dispute_resolved_at IS NOT NULL
            )
        );
    END IF;
END;
$$;

-- 2. Restrict audit log access.
REVOKE ALL PRIVILEGES ON TABLE public.audit_logs
FROM anon, authenticated;

GRANT SELECT ON TABLE public.audit_logs TO authenticated;

-- 3. Record transaction creation and updates in the audit log.
CREATE OR REPLACE FUNCTION public.log_transaction_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.audit_logs (
            actor_id,
            action,
            entity_type,
            entity_id,
            new_values
        )
        VALUES (
            auth.uid(),
            'transaction_created',
            'transaction',
            NEW.id,
            to_jsonb(NEW)
        );

        RETURN NEW;

    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO public.audit_logs (
            actor_id,
            action,
            entity_type,
            entity_id,
            old_values,
            new_values
        )
        VALUES (
            auth.uid(),
            'transaction_updated',
            'transaction',
            NEW.id,
            to_jsonb(OLD),
            to_jsonb(NEW)
        );

        RETURN NEW;
    END IF;

    RETURN NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.log_transaction_changes()
FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS transactions_audit_log_trigger
ON public.transactions;

CREATE TRIGGER transactions_audit_log_trigger
AFTER INSERT OR UPDATE ON public.transactions
FOR EACH ROW
EXECUTE FUNCTION public.log_transaction_changes();

-- 4. Harden transaction creation from accepted offers.
CREATE OR REPLACE FUNCTION public.create_transaction_from_accepted_offer(
    p_offer_id UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_user_id UUID;
    v_offer public.offers%ROWTYPE;
    v_listing public.listings%ROWTYPE;
    v_seller_profile public.seller_profiles%ROWTYPE;
    v_buyer_role TEXT;
    v_seller_role TEXT;
    v_agreed_price NUMERIC(12,2);
    v_transaction_id UUID;
    v_reference TEXT;
BEGIN
    v_user_id := auth.uid();

    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.';
    END IF;

    SELECT *
    INTO v_offer
    FROM public.offers
    WHERE id = p_offer_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Offer not found.';
    END IF;

    IF v_user_id NOT IN (v_offer.buyer_id, v_offer.seller_id) THEN
        RAISE EXCEPTION 'You are not a participant in this offer.';
    END IF;

    IF v_offer.offer_status <> 'accepted' THEN
        RAISE EXCEPTION 'Only accepted offers can create transactions.';
    END IF;

    SELECT role
    INTO v_buyer_role
    FROM public.profiles
    WHERE id = v_offer.buyer_id;

    IF v_buyer_role IS DISTINCT FROM 'customer' THEN
        RAISE EXCEPTION 'The buyer must have a customer account.';
    END IF;

    SELECT role
    INTO v_seller_role
    FROM public.profiles
    WHERE id = v_offer.seller_id;

    IF v_seller_role IS DISTINCT FROM 'seller' THEN
        RAISE EXCEPTION 'The seller must have a seller account.';
    END IF;

    SELECT *
    INTO v_seller_profile
    FROM public.seller_profiles
    WHERE id = v_offer.seller_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Seller profile not found.';
    END IF;

    IF v_seller_profile.verification_status <> 'verified'
       OR v_seller_profile.store_status <> 'active' THEN
        RAISE EXCEPTION 'The seller store must be active and verified.';
    END IF;

    SELECT *
    INTO v_listing
    FROM public.listings
    WHERE id = v_offer.listing_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'The listing associated with this offer was not found.';
    END IF;

    IF v_listing.seller_id <> v_offer.seller_id THEN
        RAISE EXCEPTION 'The listing does not belong to this seller.';
    END IF;

    IF v_listing.listing_status <> 'published' THEN
        RAISE EXCEPTION 'The listing is no longer published.';
    END IF;

    v_agreed_price := COALESCE(
        v_offer.seller_response_price,
        v_offer.offered_price
    );

    v_reference :=
        'NK-' ||
        TO_CHAR(CURRENT_TIMESTAMP, 'YYYYMMDD') ||
        '-' ||
        UPPER(
            SUBSTRING(
                REPLACE(gen_random_uuid()::TEXT, '-', ''),
                1,
                8
            )
        );

    INSERT INTO public.transactions (
        transaction_reference,
        offer_id,
        listing_id,
        buyer_id,
        seller_id,
        transaction_type,
        agreed_price,
        currency_code
    )
    VALUES (
        v_reference,
        v_offer.id,
        v_offer.listing_id,
        v_offer.buyer_id,
        v_offer.seller_id,
        v_listing.listing_type,
        v_agreed_price,
        v_offer.currency_code
    )
    RETURNING id INTO v_transaction_id;

    RETURN v_transaction_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_transaction_from_accepted_offer(UUID)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.create_transaction_from_accepted_offer(UUID)
TO authenticated;

-- 5. Require a completed transaction before a customer can submit a review.
DROP POLICY IF EXISTS "Customers submit reviews"
ON public.reviews;

CREATE POLICY "Customers submit reviews"
ON public.reviews
FOR INSERT
TO authenticated
WITH CHECK (
    reviewer_id = (SELECT auth.uid())
    AND review_status = 'pending'
    AND EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = (SELECT auth.uid())
          AND p.role = 'customer'
    )
    AND EXISTS (
        SELECT 1
        FROM public.transactions t
        WHERE t.listing_id = reviews.listing_id
          AND t.buyer_id = (SELECT auth.uid())
          AND t.seller_id = reviews.seller_id
          AND t.transaction_status = 'completed'
    )
);

-- 6. Only show published listings from active, verified stores publicly.
DROP POLICY IF EXISTS "Public read published listings"
ON public.listings;

CREATE POLICY "Public read published listings"
ON public.listings
FOR SELECT
TO anon, authenticated
USING (
    listing_status = 'published'
    AND EXISTS (
        SELECT 1
        FROM public.seller_profiles sp
        WHERE sp.id = listings.seller_id
          AND sp.store_status = 'active'
          AND sp.verification_status = 'verified'
    )
);

COMMIT;
