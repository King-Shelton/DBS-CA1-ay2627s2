-- ============================================
-- TEST CALLS
-- Run these one at a time in pgAdmin (highlight the lines, F5).
--
-- The good calls that change data sit inside BEGIN ... ROLLBACK
-- so the sample data stays the same after testing.
-- The "should fail" calls are left on their own, each one should
-- stop with the message written next to it.
--
-- Members used below (all from SeedData.sql):
--   2 johnsmith   completed orders with products 1, 3, 5, 11, 17
--   3 janetaylor
--   4 mikewong    product 4 is in an order that's still PACKING
--   6 davidtan    product 9 is in a CANCELLED order
-- ============================================


-- ============================================
-- REVIEWS: create_review
-- ============================================

-- works: johnsmith reviews product 3 from his completed order 21
BEGIN;
CALL public.create_review(2, 3, 5, 'Big enough for a full day out. Handle is comfy too.');
SELECT * FROM public.review WHERE member_id = 2 AND product_id = 3;
ROLLBACK;

-- should fail: "You can only review products from your completed orders."
CALL public.create_review(2, 4, 4, 'Never bought this one');     -- never ordered
CALL public.create_review(4, 4, 4, 'Still waiting for it');      -- order is PACKING
CALL public.create_review(6, 9, 4, 'Cancelled this order');      -- order is CANCELLED

-- should fail: "You've already reviewed this product. You can edit your old review instead."
CALL public.create_review(2, 1, 4, 'Second review of the same bottle');

-- should fail: "Please pick a rating from 1 to 5."
CALL public.create_review(2, 3, 0, 'Rating too low');
CALL public.create_review(2, 3, 6, 'Rating too high');
CALL public.create_review(2, 3, NULL, 'No rating');

-- should fail: "Your review can't be empty."
CALL public.create_review(2, 3, 4, '   ');

-- should fail: "Your review is too long. Please keep it to 1000 characters or less."
CALL public.create_review(2, 3, 4, repeat('a', 1001));

-- should fail: "That product doesn't exist."
CALL public.create_review(2, 999, 4, 'Ghost product');


-- ============================================
-- REVIEWS: update_review
-- ============================================

-- works: johnsmith edits his own review 1, updated_at gets filled in
BEGIN;
CALL public.update_review(2, 1, 3, 'Dropped it again and the lid cracked this time. Still works though.');
SELECT id, rating, review_text, updated_at FROM public.review WHERE id = 1;
ROLLBACK;

-- should fail: "You can only edit your own reviews."  (review 2 belongs to lisamei)
CALL public.update_review(2, 2, 1, 'Trying to edit someone else''s review');

-- should fail: "That review doesn't exist."
CALL public.update_review(2, 999, 3, 'No such review');

-- should fail: "Please pick a rating from 1 to 5."
CALL public.update_review(2, 1, 9, 'Bad rating');

-- should fail: "Your review can't be empty."
CALL public.update_review(2, 1, 3, '');


-- ============================================
-- REVIEWS: delete_review
-- ============================================

-- works: johnsmith deletes review 1, comments 11 and 12 on it go too
BEGIN;
CALL public.delete_review(2, 1);
SELECT COUNT(*) AS review_left FROM public.review WHERE id = 1;                   -- 0
SELECT COUNT(*) AS comments_left FROM public.review_comment WHERE review_id = 1;  -- 0
ROLLBACK;

-- should fail: "You can only delete your own reviews."
CALL public.delete_review(3, 1);

-- should fail: "That review doesn't exist."
CALL public.delete_review(2, 999);


-- ============================================
-- REVIEWS: get_reviews, get_product_reviews, get_reviewable_products
-- ============================================

-- johnsmith's reviews: 7 and 1, both with 2 comments
SELECT * FROM public.get_reviews(2);

-- member with no reviews gives an empty table, not an error
SELECT * FROM public.get_reviews(5);

-- should fail: "That member doesn't exist."
SELECT * FROM public.get_reviews(999);

-- product 1 has 3 reviews, average 4.0
SELECT * FROM public.get_product_reviews(1);

-- product 4 has no reviews yet, empty table
SELECT * FROM public.get_product_reviews(4);

-- should fail: "That product doesn't exist."
SELECT * FROM public.get_product_reviews(999);

-- johnsmith can still review products 3, 11 and 17
SELECT * FROM public.get_reviewable_products(2);


-- ============================================
-- COMMENTS: create_comment
-- ============================================

-- works: janetaylor comments on johnsmith's review 7
BEGIN;
CALL public.create_comment(3, 7, NULL, 'Does the straw lid come apart for cleaning?');
SELECT * FROM public.review_comment WHERE review_id = 7 ORDER BY id;
ROLLBACK;

-- works: johnsmith replies on his own review (replies are allowed,
-- only starting a new comment isn't)
BEGIN;
CALL public.create_comment(2, 7, 9, 'Also it''s been 2 months now, still no leaks.');
SELECT * FROM public.review_comment WHERE review_id = 7 ORDER BY id;
ROLLBACK;

-- should fail: "You can't start a comment on your own review, but you can reply to other people's comments."
CALL public.create_comment(2, 7, NULL, 'Commenting on my own review');

-- should fail: "You can only reply to a comment on the same review."
-- (comment 1 is on review 4, not review 7)
CALL public.create_comment(3, 7, 1, 'Wrong review');

-- should fail: "That comment has been removed, so you can't reply to it."
CALL public.create_comment(3, 9, 13, 'Replying to a removed comment');

-- should fail: "The comment you're replying to doesn't exist."
CALL public.create_comment(3, 7, 999, 'Ghost parent');

-- should fail: "That review doesn't exist."
CALL public.create_comment(3, 999, NULL, 'Ghost review');

-- should fail: "That member doesn't exist."
CALL public.create_comment(999, 7, NULL, 'Ghost member');

-- should fail: "Your comment can't be empty."
CALL public.create_comment(3, 7, NULL, '   ');

-- should fail: "Your comment is too long. Please keep it to 500 characters or less."
CALL public.create_comment(3, 7, NULL, repeat('a', 501));


-- ============================================
-- COMMENTS: get_comments
-- ============================================

-- review 4 has 5 comments, 2 threads, the first one 3 levels deep
SELECT * FROM public.get_comments(4);

-- review 9: comment 13 shows as "[comment removed]" with no username,
-- and its reply 14 is still there
SELECT * FROM public.get_comments(9);

-- review with no comments gives an empty table, not an error
SELECT * FROM public.get_comments(14);

-- should fail: "That review doesn't exist."
SELECT * FROM public.get_comments(999);


-- ============================================
-- COMMENTS: delete_comment
-- ============================================

-- works: no replies, so janetaylor's comment 8 is deleted for real
BEGIN;
CALL public.delete_comment(3, 8);
SELECT * FROM public.get_comments(6);   -- 6 and 7 left
ROLLBACK;

-- works: comment 6 has a reply, so it's only marked as removed
BEGIN;
CALL public.delete_comment(3, 6);
SELECT * FROM public.get_comments(6);   -- 6 is "[comment removed]", 7 and 8 still there
ROLLBACK;

-- works: the reply under removed comment 13 is deleted, and 13 goes
-- with it since there's nothing left under it
BEGIN;
CALL public.delete_comment(13, 14);
SELECT * FROM public.get_comments(9);   -- only 15 and 16 left
ROLLBACK;

-- works: the whole thread on review 6 is removed from the top down.
-- the last delete clears out the two removed comments above it too
BEGIN;
CALL public.delete_comment(3, 6);    -- has replies, marked removed
CALL public.delete_comment(14, 7);   -- has a reply, marked removed
CALL public.delete_comment(3, 8);    -- no replies: 8, then 7, then 6 deleted
SELECT COUNT(*) AS comments_left FROM public.review_comment WHERE review_id = 6;   -- 0
ROLLBACK;

-- should fail: "You can only delete your own comments."  (comment 1 belongs to davidtan)
CALL public.delete_comment(2, 1);

-- should fail: "That comment has already been removed."
CALL public.delete_comment(7, 13);

-- should fail: "That comment doesn't exist."
CALL public.delete_comment(2, 999);


-- ============================================
-- DASHBOARD: get_sale_order_summary
-- Parameters in order: start date, end date, gender, product type,
-- age group, status, group by, sort by, sort direction.
-- NULL means "don't filter on this".
-- (Ages are worked out from today's date, so the age group numbers
-- below were right in Dec 2026 and can move as birthdays pass.)
-- ============================================

-- top selling product types from completed orders, highest revenue first.
-- totals on every row: 23 orders, $2499.40, 13 buyers, $108.67 average
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, 'COMPLETED', 'product_type', 'revenue', 'DESC');

-- best selling single products by units sold
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, 'COMPLETED', 'product', 'units_sold', 'DESC');

-- sales per month across every status, newest month first
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, NULL, 'month', 'group', 'DESC');

-- spending per age group: 25-34, 35-44, Under 25
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, 'COMPLETED', 'age_group', 'group', 'ASC');

-- average order value per member, highest first
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, 'COMPLETED', 'member', 'avg_order_value', 'DESC');

-- several filters at once: women, Feb to Mar 2025, latest buyer first.
-- 5 members, 5 orders, $651.10
SELECT * FROM public.get_sale_order_summary(
    '2025-02-01', '2025-03-31', 'F', NULL, NULL, 'COMPLETED', 'member', 'last_order', 'DESC');

-- men aged 35-44 buying insulated bottles: 4 orders, $292.20
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, 'M', 'Insulated Bottle', '35-44', 'COMPLETED', 'gender', 'order_count', 'ASC');

-- lower case and extra spaces in the group, sort and direction are fine
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, NULL, ' Gender ', 'revenue', 'desc');

-- nothing matches: empty table, not an error
SELECT * FROM public.get_sale_order_summary(
    '2030-01-01', '2030-12-31', NULL, NULL, NULL, NULL, 'product', 'revenue', 'DESC');

-- should fail: "The start date can't be after the end date."
SELECT * FROM public.get_sale_order_summary(
    '2025-05-01', '2025-01-01', NULL, NULL, NULL, NULL, 'product', 'revenue', 'DESC');

-- should fail: "Gender must be M or F."
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, 'X', NULL, NULL, NULL, 'product', 'revenue', 'DESC');

-- should fail: "That product type doesn't exist."
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, 'Teapot', NULL, NULL, 'product', 'revenue', 'DESC');

-- should fail: "Age group must be Under 25, 25-34, 35-44 or 45 and above."
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, '60-70', NULL, 'product', 'revenue', 'DESC');

-- should fail: "Status must be COMPLETED, PACKING or CANCELLED."
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, 'SHIPPED', 'product', 'revenue', 'DESC');

-- should fail: "You can group by product, product_type, age_group, gender, month or member."
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, NULL, 'country', 'revenue', 'DESC');

-- should fail: "You can sort by group, order_count, units_sold, revenue, avg_order_value, buyer_count or last_order."
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, NULL, 'product', 'price', 'DESC');

-- should fail: "Sort direction must be ASC or DESC."
SELECT * FROM public.get_sale_order_summary(
    NULL, NULL, NULL, NULL, NULL, NULL, 'product', 'revenue', 'UP');


-- ============================================
-- TIDY UP
-- A rolled back INSERT still uses up an id, so put both counters
-- back to where the sample data left them.
-- ============================================
SELECT setval('public.review_id_seq', (SELECT MAX(id) FROM public.review));
SELECT setval('public.review_comment_id_seq', (SELECT MAX(id) FROM public.review_comment));
