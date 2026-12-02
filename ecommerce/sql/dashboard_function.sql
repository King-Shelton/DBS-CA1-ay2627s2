-- ============================================
-- ADMIN DASHBOARD FUNCTION
-- get_sale_order_summary
--
-- Joins member, sale_order, sale_order_item and product, then
-- filters, groups and sorts the sales in one call.
--
-- Filters (pass NULL to leave one out):
--   p_start_date, p_end_date  order date range, both days included
--   p_gender                  'M' or 'F'
--   p_product_type            e.g. 'Insulated Bottle'
--   p_age_group               'Under 25', '25-34', '35-44', '45 and above'
--   p_status                  'COMPLETED', 'PACKING' or 'CANCELLED'
--
-- Group by (p_group_by):
--   'product', 'product_type', 'age_group', 'gender', 'month', 'member'
--
-- Sort by (p_sort_by), in p_sort_dir 'ASC' or 'DESC':
--   'group', 'order_count', 'units_sold', 'revenue',
--   'avg_order_value', 'buyer_count', 'last_order'
--
-- Assumptions:
--   - Revenue uses the product's current unit_price, since
--     sale_order_item doesn't store the price paid.
--   - Age is the member's age today, worked out from their dob.
-- ============================================

DROP FUNCTION IF EXISTS public.get_sale_order_summary;

CREATE OR REPLACE FUNCTION public.get_sale_order_summary(
    p_start_date DATE,
    p_end_date DATE,
    p_gender CHARACTER,
    p_product_type VARCHAR,
    p_age_group VARCHAR,
    p_status VARCHAR,
    p_group_by VARCHAR,
    p_sort_by VARCHAR,
    p_sort_dir VARCHAR
)
RETURNS TABLE (
    group_label CHARACTER VARYING,
    order_count BIGINT,
    units_sold NUMERIC,
    revenue NUMERIC,
    avg_order_value NUMERIC,
    buyer_count BIGINT,
    last_order TIMESTAMP WITHOUT TIME ZONE,
    revenue_share NUMERIC,
    -- the totals for everything that matched the filters, the same on
    -- every row. the stat cards read them off the first row
    total_orders BIGINT,
    total_revenue NUMERIC,
    total_buyers BIGINT,
    overall_avg_order_value NUMERIC
)
AS $$
DECLARE
    v_group_by VARCHAR := LOWER(TRIM(p_group_by));
    v_sort_by VARCHAR := LOWER(TRIM(p_sort_by));
    v_sort_dir VARCHAR := UPPER(TRIM(p_sort_dir));
    v_min_age INTEGER;
    v_max_age INTEGER;
    v_product_type VARCHAR;
    v_total_orders BIGINT;
    v_total_revenue NUMERIC;
    v_total_buyers BIGINT;
    v_overall_avg NUMERIC;
BEGIN
    -- ---- Check the filters ----
    IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL
       AND p_start_date > p_end_date THEN
        RAISE EXCEPTION 'The start date can''t be after the end date.';
    END IF;

    IF p_gender IS NOT NULL AND p_gender NOT IN ('M', 'F') THEN
        RAISE EXCEPTION 'Gender must be M or F.';
    END IF;

    IF p_status IS NOT NULL AND p_status NOT IN ('COMPLETED', 'PACKING', 'CANCELLED') THEN
        RAISE EXCEPTION 'Status must be COMPLETED, PACKING or CANCELLED.';
    END IF;

    IF p_product_type IS NOT NULL THEN
        SELECT product_type INTO v_product_type
        FROM public.product
        WHERE product_type = p_product_type;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'That product type doesn''t exist.';
        END IF;
    END IF;

    -- turn the age group into an age range, so the WHERE below only
    -- needs one BETWEEN. no age group means every age
    IF p_age_group IS NULL THEN
        v_min_age := 0;
        v_max_age := 200;
    ELSIF p_age_group = 'Under 25' THEN
        v_min_age := 0;
        v_max_age := 24;
    ELSIF p_age_group = '25-34' THEN
        v_min_age := 25;
        v_max_age := 34;
    ELSIF p_age_group = '35-44' THEN
        v_min_age := 35;
        v_max_age := 44;
    ELSIF p_age_group = '45 and above' THEN
        v_min_age := 45;
        v_max_age := 200;
    ELSE
        RAISE EXCEPTION 'Age group must be Under 25, 25-34, 35-44 or 45 and above.';
    END IF;

    -- ---- Check the grouping and sorting ----
    IF v_group_by IS NULL
       OR v_group_by NOT IN ('product', 'product_type', 'age_group', 'gender', 'month', 'member') THEN
        RAISE EXCEPTION 'You can group by product, product_type, age_group, gender, month or member.';
    END IF;

    IF v_sort_by IS NULL
       OR v_sort_by NOT IN ('group', 'order_count', 'units_sold', 'revenue',
                            'avg_order_value', 'buyer_count', 'last_order') THEN
        RAISE EXCEPTION 'You can sort by group, order_count, units_sold, revenue, avg_order_value, buyer_count or last_order.';
    END IF;

    IF v_sort_dir IS NULL OR v_sort_dir NOT IN ('ASC', 'DESC') THEN
        RAISE EXCEPTION 'Sort direction must be ASC or DESC.';
    END IF;

    -- ---- Totals for everything that matches ----
    -- worked out first, because adding up the grouped rows would count
    -- an order twice when it has two products in it.
    -- the WHERE here is the same as the one in the main query below
    SELECT COUNT(DISTINCT so.id),
           ROUND(SUM(soi.quantity * p.unit_price), 2),
           COUNT(DISTINCT so.member_id)
    INTO v_total_orders, v_total_revenue, v_total_buyers
    FROM public.sale_order so
    JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
    JOIN public.product p ON p.id = soi.product_id
    JOIN public.member m ON m.id = so.member_id
    WHERE (p_start_date IS NULL OR so.order_datetime >= p_start_date)
      -- + 1 so orders made during the end date are included
      AND (p_end_date IS NULL OR so.order_datetime < p_end_date + 1)
      AND (p_gender IS NULL OR m.gender = p_gender)
      AND (p_product_type IS NULL OR p.product_type = p_product_type)
      AND (p_status IS NULL OR so.status = p_status)
      AND FLOOR((CURRENT_DATE - m.dob) / 365.25) BETWEEN v_min_age AND v_max_age;

    IF v_total_orders > 0 THEN
        v_overall_avg := ROUND(v_total_revenue / v_total_orders, 2);
    END IF;

    -- ---- The grouped rows ----
    -- the inner query (the table subquery from Lecture 6) gives one
    -- row per order item, with the label of the group it belongs to.
    -- the outer query then groups and sorts on that label
    RETURN QUERY
    SELECT s.label,
           COUNT(DISTINCT s.order_id),
           SUM(s.quantity),
           ROUND(SUM(s.line_total), 2),
           ROUND(SUM(s.line_total) / COUNT(DISTINCT s.order_id), 2),
           COUNT(DISTINCT s.buyer_id),
           MAX(s.order_date),
           -- this group's slice of all the revenue, as a percentage
           CASE WHEN v_total_revenue > 0
                THEN ROUND(SUM(s.line_total) * 100 / v_total_revenue, 1)
           END,
           v_total_orders,
           v_total_revenue,
           v_total_buyers,
           v_overall_avg
    FROM (
        SELECT
            -- what each row stands for, picked by p_group_by
            CASE v_group_by
                WHEN 'product' THEN p.name
                WHEN 'product_type' THEN p.product_type
                WHEN 'member' THEN m.username
                WHEN 'gender' THEN CASE m.gender WHEN 'M' THEN 'Male' ELSE 'Female' END
                -- e.g. 2025-03. the 0 is only added for months 1 to 9
                WHEN 'month' THEN CONCAT(DATE_PART('year', so.order_datetime), '-',
                                         CASE WHEN DATE_PART('month', so.order_datetime) < 10 THEN '0' END,
                                         DATE_PART('month', so.order_datetime))
                WHEN 'age_group' THEN
                    CASE
                        WHEN FLOOR((CURRENT_DATE - m.dob) / 365.25) < 25 THEN 'Under 25'
                        WHEN FLOOR((CURRENT_DATE - m.dob) / 365.25) < 35 THEN '25-34'
                        WHEN FLOOR((CURRENT_DATE - m.dob) / 365.25) < 45 THEN '35-44'
                        ELSE '45 and above'
                    END
            END AS label,
            so.id AS order_id,
            so.member_id AS buyer_id,
            so.order_datetime AS order_date,
            soi.quantity,
            soi.quantity * p.unit_price AS line_total
        FROM public.sale_order so
        JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
        JOIN public.product p ON p.id = soi.product_id
        JOIN public.member m ON m.id = so.member_id
        WHERE (p_start_date IS NULL OR so.order_datetime >= p_start_date)
          AND (p_end_date IS NULL OR so.order_datetime < p_end_date + 1)
          AND (p_gender IS NULL OR m.gender = p_gender)
          AND (p_product_type IS NULL OR p.product_type = p_product_type)
          AND (p_status IS NULL OR so.status = p_status)
          AND FLOOR((CURRENT_DATE - m.dob) / 365.25) BETWEEN v_min_age AND v_max_age
    ) AS s
    GROUP BY s.label
    -- ORDER BY can't take ASC or DESC from a variable, so each kind of
    -- sort has an ASC line and a DESC line. a line that doesn't apply
    -- gives NULL for every row, so it has no effect.
    -- numbers, dates and labels are different types, so they can't
    -- share one CASE and each gets its own pair of lines
    ORDER BY
        CASE WHEN v_sort_dir = 'ASC' THEN
            CASE v_sort_by
                WHEN 'order_count' THEN COUNT(DISTINCT s.order_id)
                WHEN 'units_sold' THEN SUM(s.quantity)
                WHEN 'revenue' THEN SUM(s.line_total)
                WHEN 'avg_order_value' THEN SUM(s.line_total) / COUNT(DISTINCT s.order_id)
                WHEN 'buyer_count' THEN COUNT(DISTINCT s.buyer_id)
            END
        END ASC,
        CASE WHEN v_sort_dir = 'DESC' THEN
            CASE v_sort_by
                WHEN 'order_count' THEN COUNT(DISTINCT s.order_id)
                WHEN 'units_sold' THEN SUM(s.quantity)
                WHEN 'revenue' THEN SUM(s.line_total)
                WHEN 'avg_order_value' THEN SUM(s.line_total) / COUNT(DISTINCT s.order_id)
                WHEN 'buyer_count' THEN COUNT(DISTINCT s.buyer_id)
            END
        END DESC,
        CASE WHEN v_sort_by = 'last_order' AND v_sort_dir = 'ASC' THEN MAX(s.order_date) END ASC,
        CASE WHEN v_sort_by = 'last_order' AND v_sort_dir = 'DESC' THEN MAX(s.order_date) END DESC,
        CASE WHEN v_sort_by = 'group' AND v_sort_dir = 'DESC' THEN s.label END DESC,
        -- labels A to Z. this also breaks ties for every other sort
        s.label ASC;
END;
$$ LANGUAGE plpgsql;
