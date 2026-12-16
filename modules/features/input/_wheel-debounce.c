// Read by modules/features/input/wheel.nix: wheel-debounce <config> <devnode>, input events stdin to stdout.
#include <errno.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ── config ────────

static char *trim(char *s) {
  while (*s == ' ' || *s == '\t')
    s++;
  size_t n = strlen(s);
  while (n && strchr(" \t\r\n", s[n - 1]))
    s[--n] = '\0';
  return s;
}

// the window in ms the config gives the device, 0 when it names none
static long window_for(const char *config, const char *devnode) {
  const char *node = strrchr(devnode, '/');
  char path[256], name[256] = "", line[512];
  snprintf(path, sizeof path, "/sys/class/input/%s/device/name", node ? node + 1 : devnode);
  FILE *f = fopen(path, "r");
  if (!f || !fgets(name, sizeof name, f)) {
    fprintf(stderr, "error: %s: no device name\n", path);
    if (f)
      fclose(f);
    return 0;
  }
  fclose(f);
  trim(name);

  f = fopen(config, "r");
  if (!f) {
    fprintf(stderr, "error: %s: %s\n", config, strerror(errno));
    return 0;
  }
  long window = 0;
  for (int n = 1; fgets(line, sizeof line, f); n++) {
    char *s = trim(line), *eq = strrchr(s, '='), *end = NULL;
    if (*s == '\0' || *s == '#')
      continue;
    long ms = eq ? strtol(eq + 1, &end, 10) : 0;
    if (!eq || end == eq + 1 || *trim(end) != '\0' || ms < 1 || ms > 10000) {
      fprintf(stderr, "error: %s:%d: expected <device name> = <ms, 1 to 10000>\n", config, n);
      continue;
    }
    *eq = '\0';
    if (strcmp(trim(s), name) == 0)
      window = ms;
  }
  fclose(f);
  if (window)
    fprintf(stderr, "%s: wheel window %ld ms\n", name, window);
  return window;
}

// ── filter ────────

struct axis {
  int code, hires, dir;
  long long time;
};

static int sign(int v) { return (v > 0) - (v < 0); }

// drops an axis's ticks that reverse the last accepted direction within the window
static size_t filter(struct input_event *ev, size_t n, struct axis *a, long long window) {
  long long time = ev[n - 1].input_event_sec * 1000000LL + ev[n - 1].input_event_usec;
  int dir = 0;
  for (size_t i = 0; i < n; i++)
    if (ev[i].type == EV_REL && ev[i].code == a->code && ev[i].value)
      dir = sign(ev[i].value);
  for (size_t i = 0; i < n && !dir; i++)
    if (ev[i].type == EV_REL && ev[i].code == a->hires)
      dir = sign(ev[i].value);
  if (!dir)
    return n;

  long long elapsed = time - a->time;
  if (!a->dir || dir == a->dir || elapsed < 0 || elapsed >= window) {
    a->dir = dir;
    a->time = time;
    return n;
  }
  size_t kept = 0;
  for (size_t i = 0; i < n; i++)
    if (!(ev[i].type == EV_REL && (ev[i].code == a->code || ev[i].code == a->hires)))
      ev[kept++] = ev[i];
  return kept;
}

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "error: usage: wheel-debounce <config> <devnode>\n");
    return 2;
  }
  long long window = window_for(argv[1], argv[2]) * 1000LL;
  struct axis axes[] = {{REL_WHEEL, REL_WHEEL_HI_RES, 0, 0}, {REL_HWHEEL, REL_HWHEEL_HI_RES, 0, 0}};
  struct input_event frame[64];
  size_t n = 0;

  setbuf(stdin, NULL);
  while (fread(&frame[n], sizeof *frame, 1, stdin) == 1) {
    int report = frame[n].type == EV_SYN && frame[n].code == SYN_REPORT;
    n++;
    if (!report && n < sizeof frame / sizeof *frame)
      continue;
    if (report && window)
      for (size_t i = 0; i < sizeof axes / sizeof *axes; i++)
        n = filter(frame, n, &axes[i], window);
    // one write per frame, so the clone gets it at once
    if (fwrite(frame, sizeof *frame, n, stdout) != n || fflush(stdout)) {
      perror("error: stdout");
      return 1;
    }
    n = 0;
  }
  return 0;
}
