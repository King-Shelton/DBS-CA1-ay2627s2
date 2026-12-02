-- ============================================
-- COMMENT PROCEDURES & FUNCTIONS
-- Run after review_comment_tables.sql
--
-- Same idea as the review file: the database does all the checking
-- and the RAISE EXCEPTION messages are shown on the page as they are.
--
-- How the nesting works:
--   parent_id NULL      -> top level comment on the review
--   parent_id filled in -> reply to that comment
-- get_comments returns one flat list, oldest first, and the product
-- page puts each reply under its parent.
-- ============================================

DROP PROCEDURE IF EXISTS public.create_comment;
DROP PROCEDURE IF EXISTS public.delete_comment;
DROP FUNCTION IF EXISTS public.get_comments;


-- ============================================
-- create_comment
-- p_parent_id is NULL for a new comment, or the id of the comment
-- being replied to.
-- The review's author can't start a top level comment on their own
-- review, but they can reply to other people.
-- ============================================
CREATE OR REPLACE PROCEDURE public.create_comment(
    p_member_id INTEGER,
    p_review_id INTEGER,
    p_parent_id INTEGER,
    p_comment_text VARCHAR
)
AS $$
DECLARE
    v_comment_text VARCHAR := TRIM(p_comment_text);
    v_member_id INTEGER;
    v_review_author_id INTEGER;
    v_parent_review_id INTEGER;
    v_parent_removed BOOLEAN;
BEGIN
    -- ---- Check the input first ----
    IF v_comment_text IS NULL OR v_comment_text = '' THEN
        RAISE EXCEPTION 'Your comment can''t be empty.';
    END IF;

    IF LENGTH(v_comment_text) > 500 THEN
        RAISE EXCEPTION 'Your comment is too long. Please keep it to 500 characters or less.';
    END IF;

    -- ---- Check the member ----
    SELECT id INTO v_member_id
    FROM public.member
    WHERE id = p_member_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'That member doesn''t exist.';
    END IF;

    -- ---- Check the review, and keep who wrote it ----
    SELECT member_id INTO v_review_author_id
    FROM public.review
    WHERE id = p_review_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'That review doesn''t exist.';
    END IF;

    IF p_parent_id IS NULL THEN
        -- ---- Top level comment ----
        IF v_review_author_id = p_member_id THEN
            RAISE EXCEPTION 'You can''t start a comment on your own review, but you can reply to other people''s comments.';
        END IF;
    ELSE
        -- ---- Reply ----
        SELECT review_id, is_removed INTO v_parent_review_id, v_parent_removed
        FROM public.review_comment
        WHERE id = p_parent_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'The comment you''re replying to doesn''t exist.';
        END IF;

        -- the table can't check this one on its own, so it's done here.
        -- without it a reply could end up under a different review
        IF v_parent_review_id <> p_review_id THEN
            RAISE EXCEPTION 'You can only reply to a comment on the same review.';
        END IF;

        IF v_parent_removed THEN
            RAISE EXCEPTION 'That comment has been removed, so you can''t reply to it.';
        END IF;
    END IF;

    INSERT INTO public.review_comment (review_id, member_id, parent_id, comment_text)
    VALUES (p_review_id, p_member_id, p_parent_id, v_comment_text);
END;
$$ LANGUAGE plpgsql;


-- ============================================
-- get_comments
-- Every comment on one review, oldest first, so replies always come
-- after the comment they answer.
-- A removed comment still comes back (so its replies have something
-- to sit under), but with its text and username hidden.
-- ============================================
CREATE OR REPLACE FUNCTION public.get_comments(p_review_id INTEGER)
RETURNS TABLE (
    comment_id INTEGER,
    parent_id INTEGER,
    member_id INTEGER,
    username CHARACTER VARYING,
    comment_text CHARACTER VARYING,
    is_removed BOOLEAN,
    created_at TIMESTAMP WITHOUT TIME ZONE
)
AS $$
DECLARE
    v_review_id INTEGER;
BEGIN
    SELECT id INTO v_review_id
    FROM public.review
    WHERE id = p_review_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'That review doesn''t exist.';
    END IF;

    RETURN QUERY
    SELECT c.id,
           c.parent_id,
           c.member_id,
           -- hide who wrote it once it's removed
           CASE WHEN c.is_removed THEN NULL ELSE m.username END,
           CASE WHEN c.is_removed THEN '[comment removed]' ELSE c.comment_text END,
           c.is_removed,
           c.created_at
    FROM public.review_comment c
    JOIN public.member m ON m.id = c.member_id
    WHERE c.review_id = p_review_id
    -- id breaks the tie if two comments have the same time
    ORDER BY c.created_at, c.id;
END;
$$ LANGUAGE plpgsql;


-- ============================================
-- delete_comment
-- Only the member who wrote the comment can delete it.
--
-- No replies under it  -> the row is deleted for real.
-- Has replies under it -> it's marked as removed and its text is
--                         cleared, so the replies keep their place.
--
-- After a real delete, the loop walks up the thread. If the comment
-- above was already removed and now has no replies left, it has
-- nothing to show anymore, so it gets deleted too.
-- ============================================
CREATE OR REPLACE PROCEDURE public.delete_comment(
    p_member_id INTEGER,
    p_comment_id INTEGER
)
AS $$
DECLARE
    v_owner_id INTEGER;
    v_is_removed BOOLEAN;
    v_parent_id INTEGER;
    v_next_parent_id INTEGER;
    v_reply_id INTEGER;
BEGIN
    -- ---- Check the comment and who owns it ----
    SELECT member_id, is_removed, parent_id
    INTO v_owner_id, v_is_removed, v_parent_id
    FROM public.review_comment
    WHERE id = p_comment_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'That comment doesn''t exist.';
    END IF;

    IF v_is_removed THEN
        RAISE EXCEPTION 'That comment has already been removed.';
    END IF;

    IF p_member_id IS NULL OR v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You can only delete your own comments.';
    END IF;

    -- ---- Does anyone reply to it? ----
    -- SELECT INTO only needs one row to set FOUND
    SELECT id INTO v_reply_id
    FROM public.review_comment
    WHERE parent_id = p_comment_id;

    IF FOUND THEN
        -- keep the row so the replies still have a parent
        UPDATE public.review_comment
        SET is_removed = TRUE,
            comment_text = NULL
        WHERE id = p_comment_id;
    ELSE
        DELETE FROM public.review_comment WHERE id = p_comment_id;

        -- ---- Tidy up removed comments left with no replies ----
        WHILE v_parent_id IS NOT NULL LOOP
            SELECT is_removed, parent_id INTO v_is_removed, v_next_parent_id
            FROM public.review_comment
            WHERE id = v_parent_id;

            -- stop at the first comment that's still showing
            EXIT WHEN NOT v_is_removed;

            -- stop if it still has other replies under it
            SELECT id INTO v_reply_id
            FROM public.review_comment
            WHERE parent_id = v_parent_id;

            EXIT WHEN FOUND;

            DELETE FROM public.review_comment WHERE id = v_parent_id;

            -- move one level up and check again
            v_parent_id := v_next_parent_id;
        END LOOP;
    END IF;
END;
$$ LANGUAGE plpgsql;
