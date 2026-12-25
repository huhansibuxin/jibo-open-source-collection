#include "JBSGeometry.h"
#include <stdio.h>
#include <math.h>

static int fails = 0;
static int checks = 0;

#define CHECK(cond, msg) do { \
    checks++; \
    if (!(cond)) { fails++; printf("FAIL: %s\n", msg); } \
} while (0)

static int near(double a, double b) { return fabs(a - b) < 0.001; }

static void test_split_basic(void) {
    JBSRect b = {0, 0, 390, 844};
    JBSSplitResult r;
    int ok = jbs_split(b, 0.55, 8.0, 120, 120, &r);
    CHECK(ok == 1, "split ok");
    CHECK(near(r.top.y, 0), "top y");
    CHECK(near(r.top.h + r.divider.h + r.bottom.h, 844), "total height preserved");
    CHECK(near(r.divider.y, r.top.h), "divider position");
    CHECK(near(r.bottom.y, r.top.h + 8.0), "bottom position");
    CHECK(r.bottom.h >= 120, "bottom min respected");
}

static void test_split_min_bounds(void) {
    JBSSplitResult r;
    JBSRect b = {0, 0, 390, 200};
    CHECK(jbs_split(b, 0.99, 8.0, 300, 300, &r) == 0, "infeasible rejected");

    b.w = 0;
    CHECK(jbs_split(b, 0.5, 8.0, 10, 10, &r) == 0, "zero width rejected");

    b.w = 390; b.h = 500;
    CHECK(jbs_split(b, 0.9, 8.0, 100, 100, &r) == 1, "feasible ok");
    CHECK(r.top.h >= 100 && r.bottom.h >= 100, "mins respected on clamp");
}

static void test_split_fraction_clamp(void) {
    JBSRect b = {0, 0, 390, 844};
    JBSSplitResult r;
    jbs_split(b, 0.10, 8.0, 50, 50, &r);
    CHECK(near(r.top.h, (844 - 8.0) * 0.25), "fraction low clamped to 0.25");

    jbs_split(b, 0.70, 8.0, 50, 50, &r);
    CHECK(near(r.top.h, (844 - 8.0) * 0.70), "fraction mid kept");

    jbs_split(b, 0.95, 8.0, 50, 200, &r);
    CHECK(near(r.top.h, 844 - 8.0 - 200), "minBottom wins over fraction");
    CHECK(near(r.bottom.h, 200), "bottom exactly min");
}

static void test_float_rect(void) {
    JBSRect b = {0, 0, 390, 844};
    JBSRect f;
    CHECK(jbs_float_rect(b, 0.5, 0.5, 0.5, 80, &f) == 1, "float ok");
    CHECK(near(f.w / f.h, 390.0 / 844.0), "aspect kept");
    CHECK(near(f.x + f.w / 2, 195), "centered x");
    CHECK(near(f.y + f.h / 2, 422), "centered y");

    jbs_float_rect(b, 0.5, 0.0, 0.0, 80, &f);
    CHECK(near(f.x, 0) && near(f.y, 0), "anchored top-left");

    jbs_float_rect(b, 0.5, 1.0, 1.0, 80, &f);
    CHECK(near(f.x + f.w, 390) && near(f.y + f.h, 844), "anchored bottom-right");

    jbs_float_rect(b, 0.001, 0.5, 0.5, 120, &f);
    CHECK(f.w >= 120 - 0.001, "min side respected");
}

static void test_contains(void) {
    JBSRect r = {10, 20, 100, 200};
    CHECK(jbs_rect_contains(r, 10, 20) == 1, "origin inside");
    CHECK(jbs_rect_contains(r, 110, 220) == 1, "far corner inside");
    CHECK(jbs_rect_contains(r, 9.9, 20) == 0, "left outside");
    CHECK(jbs_rect_contains(r, 200, 20) == 0, "right outside");
}

static void test_parse(void) {
    JBSRect r;
    CHECK(jbs_rect_from_string("1,2,3,4", &r) == 1, "parse ok");
    CHECK(near(r.x, 1) && near(r.h, 4), "parse values");
    CHECK(jbs_rect_from_string("1,2,3", &r) == 0, "parse short fails");
    CHECK(jbs_rect_from_string("0,0,0,10", &r) == 0, "zero width fails");
    CHECK(jbs_rect_from_string("", &r) == 0, "empty fails");
    CHECK(jbs_rect_from_string("nan,0,10,10", &r) == 0, "nan fails");
}

int main(void) {
    test_split_basic();
    test_split_min_bounds();
    test_split_fraction_clamp();
    test_float_rect();
    test_contains();
    test_parse();
    printf("checks=%d fails=%d\n", checks, fails);
    return fails ? 1 : 0;
}