// Learns the trees of KorgJudge: gradient boosting with a logistic loss, the signs cut into 64 steps.
//
//   clang -O3 -o trees trees.c && ./trees signs.txt -1 model.txt
//
// signs.txt comes from KorgRecoveryTests.testAFoldersOwnRecordings with BENCH_SIGNS. Its first line holds the number of lines and of signs,
// every other line the clip, its fifth, 1 for a right answer, a weight, and the signs. With 0 to 4 in place of -1, that fifth is left out of the
// learning, and its answers are printed with their scores (clip, right, score). That is how the limit is chosen.
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum { STEPS = 64, TREES = 300, DEPTH = 5, NODES = 2 << DEPTH };
static const double RATE = 0.08, HOLD = 5;
typedef struct { int sign, step, left, right; double value; } Node;
static int order(const void *a, const void *b) { float x = *(float *)a, y = *(float *)b; return (x > y) - (x < y); }

int main(int count, char **args) {
    if (count < 4) return fprintf(stderr, "trees signs.txt fifth model.txt\n"), 1;
    FILE *in = fopen(args[1], "r"), *out = fopen(args[3], "w");
    int n, signs, left = atoi(args[2]);
    if (!in || !out || fscanf(in, "%d %d", &n, &signs) != 2) return 1;
    int *clip = malloc(n * sizeof(int)), *fifth = malloc(n * sizeof(int)), *right = malloc(n * sizeof(int)), *at = malloc(n * sizeof(int));
    float *weight = malloc(n * sizeof(float)), *x = malloc(sizeof(float) * n * signs), *g = malloc(n * sizeof(float)), *h = malloc(n * sizeof(float));
    for (int i = 0; i < n; i++) {
        if (fscanf(in, "%d %d %d %f", clip + i, fifth + i, right + i, weight + i) != 4) return 1;
        for (int j = 0; j < signs; j++) if (fscanf(in, "%f", x + (size_t)i * signs + j) != 1) return 1;
    }
    // Cut every sign so that each step holds as many answers.
    float (*cut)[STEPS] = malloc(signs * sizeof *cut);
    unsigned char *step = malloc((size_t)n * signs);
    dispatch_apply(signs, DISPATCH_APPLY_AUTO, ^(size_t j) {
        float *all = malloc(n * sizeof(float));
        int m = 0;
        for (int i = 0; i < n; i++) if (fifth[i] != left) all[m++] = x[(size_t)i * signs + j];
        qsort(all, m, sizeof(float), order);
        for (int k = 0; k < STEPS; k++) cut[j][k] = k < STEPS - 1 ? all[(long)m * (k + 1) / STEPS] : INFINITY;
        free(all);
        for (int i = 0; i < n; i++) { int k = 0; while (k < STEPS - 1 && x[(size_t)i * signs + j] > cut[j][k]) k++; step[j * n + i] = k; }
    });
    double *score = calloc(n, sizeof(double));
    srand(1);
    for (int t = 0; t < TREES; t++) {
        // Seven in ten answers for each tree, and six in ten signs for each question.
        for (int i = 0; i < n; i++) {
            double p = 1 / (1 + exp(-score[i]));
            g[i] = weight[i] * (right[i] - p); h[i] = weight[i] * (p * (1 - p) + 1e-6);
            at[i] = fifth[i] == left || rand() % 10 >= 7 ? -1 : 0;
        }
        Node tree[NODES] = {0};
        int nodes = 1, from = 0;
        for (int d = 0; d <= DEPTH && from < nodes; d++) {
            int to = nodes, wide = to - from;
            double (*sum)[STEPS][3] = calloc((size_t)signs * wide, sizeof *sum);
            dispatch_apply(signs, DISPATCH_APPLY_AUTO, ^(size_t j) {
                for (int i = 0; i < n; i++) if (at[i] >= from) { double *s = sum[j * wide + at[i] - from][step[j * n + i]]; s[0] += g[i]; s[1] += h[i]; s[2]++; }
            });
            for (int k = from; k < to; k++) {
                double G = 0, H = 0, best = 1e-3, all = 0;
                for (int q = 0; q < STEPS; q++) { double *s = sum[k - from][q]; G += s[0]; H += s[1]; all += s[2]; }
                tree[k].value = RATE * G / (H + HOLD);
                if (d == DEPTH) continue;
                int sign = -1, place = 0;
                for (int j = 0; j < signs; j++) {
                    if (rand() % 10 >= 6) continue;
                    double a = 0, b = 0, m = 0;
                    for (int q = 0; q < STEPS - 1; q++) {
                        double *s = sum[j * wide + k - from][q];
                        a += s[0]; b += s[1]; m += s[2];
                        if (m < 20 || all - m < 20) continue;
                        double gain = a * a / (b + HOLD) + (G - a) * (G - a) / (H - b + HOLD) - G * G / (H + HOLD);
                        if (gain > best) { best = gain; sign = j; place = q; }
                    }
                }
                if (sign >= 0) { tree[k].sign = sign; tree[k].step = place; tree[k].left = nodes; tree[k].right = nodes + 1; nodes += 2; }
            }
            free(sum);
            for (int i = 0; i < n; i++) if (at[i] >= from && tree[at[i]].left) at[i] = step[(size_t)tree[at[i]].sign * n + i] <= tree[at[i]].step ? tree[at[i]].left : tree[at[i]].right;
            from = to;
        }
        // Per node: its number, sign, place, left, right. An answer has the sign -1 and stands in the place.
        for (int k = 0; k < nodes; k++) {
            if (tree[k].left) fprintf(out, "%d %d %.9g %d %d ", k, tree[k].sign, cut[tree[k].sign][tree[k].step], tree[k].left, tree[k].right);
            else fprintf(out, "%d -1 %.6g 0 0 ", k, tree[k].value);
        }
        fprintf(out, "\n");
        for (int i = 0; i < n; i++) { int k = 0; while (tree[k].left) k = step[(size_t)tree[k].sign * n + i] <= tree[k].step ? tree[k].left : tree[k].right; score[i] += tree[k].value; }
    }
    if (left >= 0) for (int i = 0; i < n; i++) if (fifth[i] == left) printf("%d %d %.5f\n", clip[i], right[i], score[i]);
    return fclose(out);
}
