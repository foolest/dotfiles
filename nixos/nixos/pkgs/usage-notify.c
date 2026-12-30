/* Device-usage notifications, event-driven (no polling).
 *
 * Replaces two 1 Hz polling shell loops:
 *   mic:    pw-dump | jq every second          -> PipeWire registry/node events
 *   camera: fuser /dev/video* every second     -> inotify on the device nodes,
 *           with a /proc/<pid>/fd scan only when a device opens/closes
 *
 * When nothing happens both modes block in the kernel (PipeWire main loop /
 * inotify read) and consume no CPU. Modes:
 *   device-usage-notify --mic     notify when a Stream/Input/Audio node runs
 *   device-usage-notify --camera  notify when a process opens /dev/video*
 *   device-usage-notify --bar-status  print bar indicator text (or nothing)
 *
 * The --mic/--camera modes also publish their active state to
 * $XDG_RUNTIME_DIR/device-usage/{mic,camera} and signal mangobar on every
 * change, so its custom/devices module can show a persistent indicator
 * (see "Bar indicator state" below). The indicator reflects reality
 * including streams/holders that predate startup, unlike notifications.
 *
 * Notification text and stdout log lines match the previous shell watchers.
 * Streams/holders already active at startup stay silent (baseline), and a
 * stream/holder that stops is forgotten so a later restart notifies again.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>
#include <spawn.h>
#include <signal.h>

#ifndef NOTIFY_SEND_PATH
#define NOTIFY_SEND_PATH "notify-send"
#endif

extern char **environ;

/* ------------------------------------------------------------------ */
/* small helpers                                                      */
/* ------------------------------------------------------------------ */

static void *xrealloc(void *ptr, size_t size)
{
	void *p = realloc(ptr, size);
	if (!p) {
		fprintf(stderr, "out of memory\n");
		exit(1);
	}
	return p;
}

static char *xstrdup(const char *s)
{
	char *p = strdup(s);
	if (!p) {
		fprintf(stderr, "out of memory\n");
		exit(1);
	}
	return p;
}

/* Fire one notification. Spawned only on an actual start event, so its
 * cost is amortized over user actions, not time. The NOTIFY_SEND env var
 * overrides the binary, but only in test builds
 * (-DALLOW_NOTIFY_SEND_ENV); the installed binary always uses the baked-in
 * absolute path so session environment cannot redirect execution. */
static void notify_user(const char *app, const char *summary, const char *body)
{
#ifdef ALLOW_NOTIFY_SEND_ENV
	const char *path = getenv("NOTIFY_SEND");
#else
	const char *path = NULL;
#endif
	char app_arg[64];
	pid_t pid;

	if (!path || !*path)
		path = NOTIFY_SEND_PATH;
	snprintf(app_arg, sizeof(app_arg), "--app-name=%s", app);
	char *argv[] = { (char *)path, app_arg, (char *)summary, (char *)body, NULL };
	int rc = posix_spawnp(&pid, path, NULL, NULL, argv, environ);
	if (rc != 0)
		fprintf(stderr, "failed to spawn %s: %s\n", path, strerror(rc));
}

/* ------------------------------------------------------------------ */
/* Bar indicator state (mangobar custom/devices module)               */
/*                                                                    */
/* --mic/--camera publish "1"/"0" state files under                   */
/* $XDG_RUNTIME_DIR/device-usage/ and, on every change, send          */
/* SIGRTMIN+BAR_SIGNAL_OFFSET to mangobar, whose custom module then   */
/* re-runs --bar-status. Mangobar renders no entry at all for empty   */
/* output, so the indicator only exists while a device is active.     */
/* BAR_SIGNAL_OFFSET must match "signal" in mangobar.nix. Mangobar     */
/* blocks RT signals until its handlers are installed (see             */
/* patches/mangobar-block-rt-signals.patch), so early signals stay      */
/* pending instead of terminating it.                                  */
/* ------------------------------------------------------------------ */

#define BAR_SIGNAL_OFFSET 8
#define BAR_STATE_SUBDIR "device-usage"

static void read_comm(pid_t pid, char *buf, size_t size);

static void state_path(char *buf, size_t size, const char *name)
{
	const char *rt = getenv("XDG_RUNTIME_DIR");

	if (!rt || !*rt)
		rt = "/tmp";
	snprintf(buf, size, "%s/%s/%s", rt, BAR_STATE_SUBDIR, name);
}

/* The state dir must be a real directory owned by us with no group/other
 * access. $XDG_RUNTIME_DIR is a per-user 0700 tmpfs, so this normally
 * holds; the checks matter for the "/tmp" fallback when the variable is
 * unset, where another local user could pre-plant the predictable path
 * (e.g. as a symlink) to redirect the state-file writes. */
static bool state_dir_ok(const char *dir)
{
	struct stat st;

	if (lstat(dir, &st) != 0)
		return false;
	return S_ISDIR(st.st_mode) && st.st_uid == geteuid() &&
	       (st.st_mode & 0077) == 0;
}

static bool ensure_state_dir(void)
{
	char dir[PATH_MAX];
	const char *rt = getenv("XDG_RUNTIME_DIR");

	if (!rt || !*rt)
		rt = "/tmp";
	snprintf(dir, sizeof(dir), "%s/%s", rt, BAR_STATE_SUBDIR);
	if (state_dir_ok(dir))
		return true;
	if (mkdir(dir, 0700) == 0)
		return state_dir_ok(dir);
	if (errno == EEXIST && state_dir_ok(dir))
		return true;
	fprintf(stderr, "cannot create trusted state dir %s: %s\n", dir,
		strerror(errno));
	return false;
}

/* The real mangobar runs as the nix-wrapped binary ".mangobar-wrapped",
 * upstream as "mangobar". Match the executable basename exactly: a
 * substring match could signal an unrelated same-session process whose
 * binary merely contains "mangobar" in its name, and SIGRTMIN's default
 * action is to terminate the target. */
static bool exe_is_mangobar(const char *target)
{
	const char *base = strrchr(target, '/');

	base = base ? base + 1 : target;
	return strcmp(base, "mangobar") == 0 ||
	       strcmp(base, ".mangobar-wrapped") == 0;
}

/* Signal one candidate pid. The pidfd pins the exact process resolved
 * here, so the signal can never land on a reused pid if the process
 * exits between the /proc scan and the kill. The exe check uses
 * /proc/<pid>/exe after pinning: if the pinned process has exited and
 * the pid been reused in between, the check may read the wrong exe, but
 * pidfd_send_signal then still targets only the pinned (dead) process
 * and fails harmlessly — a missed signal, never a wrong one. */
static void signal_bar_pid(pid_t pid)
{
	char path[64];
	char target[PATH_MAX];
	ssize_t len;
	int pidfd;

#ifdef SYS_pidfd_open
	pidfd = (int)syscall(SYS_pidfd_open, pid, 0);
	if (pidfd < 0)
		return;
	snprintf(path, sizeof(path), "/proc/%ld/exe", (long)pid);
	len = readlink(path, target, sizeof(target) - 1);
	if (len >= 0) {
		target[len] = '\0';
		if (exe_is_mangobar(target))
			(void)syscall(SYS_pidfd_send_signal, pidfd,
				      SIGRTMIN + BAR_SIGNAL_OFFSET, NULL, 0);
	}
	close(pidfd);
#else
	snprintf(path, sizeof(path), "/proc/%ld/exe", (long)pid);
	len = readlink(path, target, sizeof(target) - 1);
	if (len >= 0) {
		target[len] = '\0';
		if (exe_is_mangobar(target))
			kill(pid, SIGRTMIN + BAR_SIGNAL_OFFSET);
	}
#endif
}

static void signal_bar(void)
{
	DIR *proc = opendir("/proc");
	struct dirent *de;

	if (!proc)
		return;
	while ((de = readdir(proc)) != NULL) {
		char *end;
		long pid_long;

		if (de->d_name[0] < '0' || de->d_name[0] > '9')
			continue;
		pid_long = strtol(de->d_name, &end, 10);
		if (*end != '\0' || pid_long == (long)getpid())
			continue;
		signal_bar_pid((pid_t)pid_long);
	}
	closedir(proc);
}

static bool publish_device_state(const char *name, bool active)
{
	char tmp[PATH_MAX + 32];
	char final[PATH_MAX];
	const char *text = active ? "1\n" : "0\n";
	size_t len = 2, off = 0;
	int fd;

	if (!ensure_state_dir())
		return false;
	state_path(final, sizeof(final), name);
	snprintf(tmp, sizeof(tmp), "%s.tmp.%ld", final, (long)getpid());
	/* O_EXCL|O_NOFOLLOW: never write through a planted symlink at the
	 * predictable tmp path. A stale tmp from a crashed earlier process
	 * with a recycled pid is unlinked and retried once. */
	fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
	if (fd < 0 && errno == EEXIST) {
		unlink(tmp);
		fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
	}
	if (fd < 0) {
		fprintf(stderr, "cannot write %s: %s\n", tmp, strerror(errno));
		return false;
	}
	while (off < len) {
		ssize_t n = write(fd, text + off, len - off);

		if (n < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		off += (size_t)n;
	}
	if (off != len || close(fd) != 0 || rename(tmp, final) != 0) {
		fprintf(stderr, "cannot publish %s: %s\n", final,
			strerror(errno));
		unlink(tmp);
		return false;
	}
	signal_bar();
	return true;
}

/* Publish only on change: *published holds the last value successfully
 * sent (-1 = never, so the initial state is always published once). On
 * failure *published is left unchanged so the next state update retries
 * instead of leaving the bar stale until the following change. */
static void update_device_state(int *published, const char *name, bool active)
{
	int v = active ? 1 : 0;

	if (*published == v)
		return;
	if (publish_device_state(name, active))
		*published = v;
}

static bool read_device_state(const char *name)
{
	char path[PATH_MAX];
	char buf[8] = { 0 };
	FILE *f;
	size_t n;

	state_path(path, sizeof(path), name);
	f = fopen(path, "r");
	if (!f)
		return false;
	n = fread(buf, 1, sizeof(buf) - 1, f);
	fclose(f);
	return n > 0 && buf[0] == '1';
}

/* ================================================================== */
/* Mic mode: PipeWire registry + node/client info events              */
/* ================================================================== */

#include <pipewire/pipewire.h>
#include <spa/utils/dict.h>

struct client_entry {
	uint32_t id;
	struct pw_client *proxy;
	struct spa_hook hook;
	char pid[24]; /* pipewire.sec.pid, or "?" */
};

struct node_entry {
	uint32_t id; /* global id */
	struct pw_node *proxy;
	struct spa_hook hook;
	char *serial; /* object.serial as string, or "?" */
	uint32_t client_id;
	char proc_pid[24]; /* node application.process.id, or "" if unset */
	char app[256]; /* application.name, else node.name, else "unknown" */
	bool is_mic_stream; /* media.class == "Stream/Input/Audio" */
	bool running; /* currently counted as running (already notified) */
};

/* Entries are heap-allocated individually: their addresses are handed to
 * PipeWire as listener data, so they must stay stable across array growth. */
static struct client_entry **clients;
static size_t n_clients, clients_cap;
static struct node_entry **nodes;
static size_t n_nodes, nodes_cap;
static bool mic_baseline = true;
static bool mic_second_sync_sent = false;
static bool mic_debug = false;
static int mic_sync_seq; /* seq of the sync currently outstanding */
static struct pw_core *mic_core;
static struct pw_main_loop *mic_loop;
static struct pw_registry *mic_registry;

static const char *dict_get(const struct spa_dict *dict, const char *key)
{
	return dict ? spa_dict_lookup(dict, key) : NULL;
}

static struct client_entry *find_client(uint32_t id)
{
	for (size_t i = 0; i < n_clients; i++)
		if (clients[i]->id == id)
			return clients[i];
	return NULL;
}

static const char *client_pid(uint32_t client_id)
{
	struct client_entry *c = find_client(client_id);
	return c ? c->pid : "?";
}

static int mic_bar_published = -1;

/* The bar shows any currently running capture stream, including ones
 * that predate startup (notification baseline does not apply here). */
static void mic_update_bar_state(void)
{
	bool active = false;

	for (size_t i = 0; i < n_nodes; i++)
		if (nodes[i]->running)
			active = true;
	update_device_state(&mic_bar_published, "mic", active);
}

/* PipeWire props and /proc comm are controlled by the processes being
 * reported on; scrub control characters so a crafted app name cannot
 * forge extra journal lines or inject terminal escapes via the log. */
static void sanitize_str(char *s)
{
	for (unsigned char *p = (unsigned char *)s; *p; p++)
		if (*p < 0x20 || *p == 0x7f)
			*p = '?';
}

static void copy_str(char *dst, size_t dst_size, const char *src)
{
	snprintf(dst, dst_size, "%s", src);
	sanitize_str(dst);
}

/* Extract identity fields from a props dict into the entry (absent keys
 * leave previously known values untouched, since info events may be
 * partial updates). */
static void node_update_from_props(struct node_entry *e, const struct spa_dict *props)
{
	const char *v;

	if (!props)
		return;
	v = dict_get(props, PW_KEY_MEDIA_CLASS);
	if (v)
		e->is_mic_stream = strcmp(v, "Stream/Input/Audio") == 0;
	v = dict_get(props, PW_KEY_OBJECT_SERIAL);
	if (v) {
		free(e->serial);
		e->serial = xstrdup(v);
		sanitize_str(e->serial);
	}
	v = dict_get(props, PW_KEY_CLIENT_ID);
	if (v)
		e->client_id = (uint32_t)strtoul(v, NULL, 10);
	v = dict_get(props, PW_KEY_APP_PROCESS_ID);
	if (v)
		copy_str(e->proc_pid, sizeof(e->proc_pid), v);
	v = dict_get(props, PW_KEY_APP_NAME);
	if (!v)
		v = dict_get(props, PW_KEY_NODE_NAME);
	if (v)
		copy_str(e->app, sizeof(e->app), v);
}

static void mic_node_info(void *data, const struct pw_node_info *info)
{
	struct node_entry *e = data;
	bool now_running;

	node_update_from_props(e, info->props);
	if (mic_debug)
		fprintf(stderr, "node-info id=%u state=%s class=%s serial=%s client=%u baseline=%d\n",
			e->id, pw_node_state_as_string(info->state),
			e->is_mic_stream ? "Stream/Input/Audio" : "-",
			e->serial, e->client_id, mic_baseline);
	now_running = e->is_mic_stream && info->state == PW_NODE_STATE_RUNNING;
	if (now_running && !e->running) {
		e->running = true;
		if (!mic_baseline) {
			/* Prefer the node's own application.process.id:
			 * for PulseAudio-compat clients the PipeWire
			 * client belongs to pipewire-pulse, so its pid
			 * would just name the server. Native clients do
			 * not always set the node prop, hence the
			 * client lookup as fallback. */
			const char *pid = e->proc_pid[0] ? e->proc_pid
						     : client_pid(e->client_id);
			char body[320];
			printf("microphone in use: %s pid=%s serial=%s\n",
			       e->app, pid, e->serial);
			fflush(stdout);
			snprintf(body, sizeof(body), "%s (pid %s) started capturing audio",
				 e->app, pid);
			notify_user("Microphone", "Microphone in use", body);
		}
	} else if (!now_running) {
		e->running = false;
	}
	mic_update_bar_state();
}

static const struct pw_node_events mic_node_events = {
	.version = PW_VERSION_NODE_EVENTS,
	.info = mic_node_info,
};

static void mic_client_info(void *data, const struct pw_client_info *info)
{
	struct client_entry *c = data;
	const char *v = dict_get(info->props, "pipewire.sec.pid");

	if (v)
		copy_str(c->pid, sizeof(c->pid), v);
}

static const struct pw_client_events mic_client_events = {
	.version = PW_VERSION_CLIENT_EVENTS,
	.info = mic_client_info,
};

static void mic_registry_global(void *data, uint32_t id, uint32_t permissions,
				const char *type, uint32_t version,
				const struct spa_dict *props)
{
	(void)data; (void)permissions; (void)version;

	if (strcmp(type, PW_TYPE_INTERFACE_Node) == 0) {
		struct node_entry *e = xrealloc(NULL, sizeof(*e));
		if (n_nodes == nodes_cap) {
			nodes_cap = nodes_cap ? nodes_cap * 2 : 16;
			nodes = xrealloc(nodes, nodes_cap * sizeof(*nodes));
		}
		nodes[n_nodes++] = e;
		memset(e, 0, sizeof(*e));
		e->id = id;
		e->serial = xstrdup("?");
		e->client_id = PW_ID_ANY;
		copy_str(e->app, sizeof(e->app), "unknown");
		node_update_from_props(e, props);
		e->proxy = pw_registry_bind(mic_registry, id,
					    PW_TYPE_INTERFACE_Node,
					    PW_VERSION_NODE, 0);
		if (e->proxy)
			pw_node_add_listener(e->proxy, &e->hook,
					     &mic_node_events, e);
	} else if (strcmp(type, PW_TYPE_INTERFACE_Client) == 0) {
		struct client_entry *c = xrealloc(NULL, sizeof(*c));
		if (n_clients == clients_cap) {
			clients_cap = clients_cap ? clients_cap * 2 : 16;
			clients = xrealloc(clients, clients_cap * sizeof(*clients));
		}
		clients[n_clients++] = c;
		memset(c, 0, sizeof(*c));
		c->id = id;
		copy_str(c->pid, sizeof(c->pid), "?");
		/* Registry props may already carry the pid, without
		 * waiting for the bound client's first info event. */
		{
			const char *v = dict_get(props, "pipewire.sec.pid");
			if (v)
				copy_str(c->pid, sizeof(c->pid), v);
		}
		c->proxy = pw_registry_bind(mic_registry, id,
					    PW_TYPE_INTERFACE_Client,
					    PW_VERSION_CLIENT, 0);
		if (c->proxy)
			pw_client_add_listener(c->proxy, &c->hook,
					       &mic_client_events, c);
	}
}

static void mic_registry_global_remove(void *data, uint32_t id)
{
	(void)data;
	for (size_t i = 0; i < n_nodes; i++) {
		if (nodes[i]->id == id) {
			struct node_entry *e = nodes[i];
			spa_hook_remove(&e->hook);
			if (e->proxy)
				pw_proxy_destroy((struct pw_proxy *)e->proxy);
			free(e->serial);
			free(e);
			memmove(&nodes[i], &nodes[i + 1],
				(n_nodes - i - 1) * sizeof(*nodes));
			n_nodes--;
			mic_update_bar_state();
			return;
		}
	}
	for (size_t i = 0; i < n_clients; i++) {
		if (clients[i]->id == id) {
			struct client_entry *c = clients[i];
			spa_hook_remove(&c->hook);
			if (c->proxy)
				pw_proxy_destroy((struct pw_proxy *)c->proxy);
			free(c);
			memmove(&clients[i], &clients[i + 1],
				(n_clients - i - 1) * sizeof(*clients));
			n_clients--;
			return;
		}
	}
}

static const struct pw_registry_events mic_registry_events = {
	.version = PW_VERSION_REGISTRY_EVENTS,
	.global = mic_registry_global,
	.global_remove = mic_registry_global_remove,
};

/* Roundtrip barrier, issued twice: the first done only proves the initial
 * registry dump was delivered; node/client binds are sent while that dump
 * is dispatched, so a second sync proves every initial info event has
 * also been delivered. Only then does the baseline end. */
static void mic_core_done(void *data, uint32_t id, int seq)
{
	(void)data; (void)id;
	/* Only this client issues syncs on its own core, so done events
	 * arrive solely in reply to ours: count them instead of matching
	 * the echoed seq (PipeWire does not echo it back verbatim). */
	if (mic_debug)
		fprintf(stderr, "core-done seq=%d baseline=%d second=%d\n",
			seq, mic_baseline, mic_second_sync_sent);
	if (!mic_baseline)
		return;
	if (!mic_second_sync_sent) {
		mic_second_sync_sent = true;
		mic_sync_seq++;
		pw_core_sync(mic_core, PW_ID_CORE, mic_sync_seq);
	} else {
		mic_baseline = false;
		mic_update_bar_state();
	}
}

static void mic_core_error(void *data, uint32_t id, int seq, int res,
			   const char *message)
{
	(void)data; (void)id; (void)seq;
	fprintf(stderr, "pipewire core error (%d): %s\n", res,
		message ? message : "unknown");
	/* Exit non-zero so systemd restarts us against a fresh PipeWire. */
	pw_main_loop_quit(mic_loop);
}

static const struct pw_core_events mic_core_events = {
	.version = PW_VERSION_CORE_EVENTS,
	.done = mic_core_done,
	.error = mic_core_error,
};

static struct spa_hook mic_core_hook;
static struct spa_hook mic_registry_hook;
static struct spa_source *mic_baseline_timer;

/* Watchdog: if the double-sync barrier stalls (PipeWire wedged but not
 * erroring), end the baseline anyway after a few seconds rather than
 * suppressing notifications for the whole process lifetime. */
static void mic_baseline_timer_func(void *data, uint64_t expirations)
{
	(void)data;
	(void)expirations;
	if (mic_baseline) {
		fprintf(stderr, "pipewire sync barrier timed out; "
				"ending notification baseline\n");
		mic_baseline = false;
		mic_update_bar_state();
	}
}

static int run_mic(void)
{
	struct pw_context *ctx;
	int exit_code = 1;

	pw_init(NULL, NULL);
	mic_loop = pw_main_loop_new(NULL);
	if (!mic_loop)
		return 1;
	ctx = pw_context_new(pw_main_loop_get_loop(mic_loop), NULL, 0);
	if (!ctx)
		goto out;
	mic_core = pw_context_connect(ctx, NULL, 0);
	if (!mic_core) {
		fprintf(stderr, "failed to connect to PipeWire: %s\n",
			strerror(errno));
		goto out_ctx;
	}
	pw_core_add_listener(mic_core, &mic_core_hook, &mic_core_events, NULL);
	mic_registry = pw_core_get_registry(mic_core, PW_VERSION_REGISTRY, 0);
	if (!mic_registry) {
		fprintf(stderr, "failed to get PipeWire registry\n");
		goto out_core;
	}
	pw_registry_add_listener(mic_registry, &mic_registry_hook,
				 &mic_registry_events, NULL);
	mic_sync_seq = 0;
	mic_baseline = true;
	mic_second_sync_sent = false;
	mic_debug = getenv("DEVICE_USAGE_NOTIFY_DEBUG") != NULL;
	mic_baseline_timer = pw_loop_add_timer(pw_main_loop_get_loop(mic_loop),
					       mic_baseline_timer_func, NULL);
	if (mic_baseline_timer) {
		struct timespec tv = { .tv_sec = 5, .tv_nsec = 0 };

		pw_loop_update_timer(pw_main_loop_get_loop(mic_loop),
				     mic_baseline_timer, &tv, NULL, false);
	}
	pw_core_sync(mic_core, PW_ID_CORE, mic_sync_seq);
	pw_main_loop_run(mic_loop);
	/* pw_main_loop_run returns on quit (core error) or disconnect;
	 * treat both as failure so systemd restarts against a live daemon. */
	fprintf(stderr, "pipewire main loop exited\n");
	goto out_core;
out_core:
	if (mic_core)
		pw_core_disconnect(mic_core);
out_ctx:
	pw_context_destroy(ctx);
out:
	if (mic_baseline_timer && mic_loop)
		pw_loop_destroy_source(pw_main_loop_get_loop(mic_loop),
				       mic_baseline_timer);
	pw_main_loop_destroy(mic_loop);
	pw_deinit();
	return exit_code;
}

/* ================================================================== */
/* Camera mode: inotify on /dev/video*, /proc scan only on change     */
/* ================================================================== */

struct dev_watch {
	int wd;
	char *path; /* "/dev/video0"...; NULL marks the /dev directory watch */
};

struct holder {
	pid_t pid;
	char *dev; /* "/dev/videoN" */
};

static struct dev_watch *watches;
static size_t n_watches, watches_cap;
static int cam_inotify_fd = -1;
static int cam_devdir_wd = -1;

static struct holder *holders;
static size_t n_holders, holders_cap;

static struct dev_watch *watch_by_path(const char *path)
{
	for (size_t i = 0; i < n_watches; i++)
		if (watches[i].path && strcmp(watches[i].path, path) == 0)
			return &watches[i];
	return NULL;
}

static struct dev_watch *watch_by_wd(int wd)
{
	for (size_t i = 0; i < n_watches; i++)
		if (watches[i].wd == wd)
			return &watches[i];
	return NULL;
}

static void watch_remove_at(size_t i)
{
	free(watches[i].path);
	memmove(&watches[i], &watches[i + 1],
		(n_watches - i - 1) * sizeof(*watches));
	n_watches--;
}

static void holders_forget_dev(const char *dev)
{
	size_t i = 0;
	while (i < n_holders) {
		if (strcmp(holders[i].dev, dev) == 0) {
			free(holders[i].dev);
			memmove(&holders[i], &holders[i + 1],
				(n_holders - i - 1) * sizeof(*holders));
			n_holders--;
		} else {
			i++;
		}
	}
}

static bool holder_seen(pid_t pid, const char *dev)
{
	for (size_t i = 0; i < n_holders; i++)
		if (holders[i].pid == pid && strcmp(holders[i].dev, dev) == 0)
			return true;
	return false;
}

static void holder_add(pid_t pid, const char *dev)
{
	if (n_holders == holders_cap) {
		holders_cap = holders_cap ? holders_cap * 2 : 16;
		holders = xrealloc(holders, holders_cap * sizeof(*holders));
	}
	holders[n_holders].pid = pid;
	holders[n_holders].dev = xstrdup(dev);
	n_holders++;
}

static bool is_video_name(const char *name)
{
	/* Matches the old /dev/video* glob, minus the impossible empty
	 * suffix case (a bare "/dev/video" node would still pass). */
	return strncmp(name, "video", 5) == 0 && name[5] != '\0';
}

static bool pid_holds_dev(pid_t pid, const char *dev)
{
	char fd_dir[64];
	DIR *fds;
	struct dirent *fe;
	bool found = false;

	snprintf(fd_dir, sizeof(fd_dir), "/proc/%ld/fd", (long)pid);
	fds = opendir(fd_dir);
	if (!fds)
		return false;
	while (!found && (fe = readdir(fds)) != NULL) {
		char link_path[PATH_MAX];
		char target[PATH_MAX];
		ssize_t len;

		if (fe->d_name[0] == '.')
			continue;
		snprintf(link_path, sizeof(link_path), "%s/%s",
			 fd_dir, fe->d_name);
		len = readlink(link_path, target, sizeof(target) - 1);
		if (len < 0)
			continue;
		target[len] = '\0';
		if (strcmp(target, dev) == 0)
			found = true;
	}
	closedir(fds);
	return found;
}

/* Every pid currently holding `dev` open, via /proc/<pid>/fd. Only called
 * when inotify reported the device opened/closed, never periodically. */
static size_t scan_holders(const char *dev, pid_t **out)
{
	DIR *proc = opendir("/proc");
	size_t n = 0, cap = 0;
	pid_t *list = NULL;
	struct dirent *de;

	*out = NULL;
	if (!proc)
		return 0;
	while ((de = readdir(proc)) != NULL) {
		char *end;
		long pid_long;
		pid_t pid;

		if (de->d_name[0] < '0' || de->d_name[0] > '9')
			continue;
		pid_long = strtol(de->d_name, &end, 10);
		if (*end != '\0' || pid_long == (long)getpid())
			continue;
		pid = (pid_t)pid_long;
		if (!pid_holds_dev(pid, dev))
			continue;
		if (n == cap) {
			cap = cap ? cap * 2 : 8;
			list = xrealloc(list, cap * sizeof(*list));
		}
		list[n++] = pid;
	}
	closedir(proc);
	*out = list;
	return n;
}

static void read_comm(pid_t pid, char *buf, size_t size)
{
	char path[64];
	FILE *f;

	copy_str(buf, size, "unknown");
	snprintf(path, sizeof(path), "/proc/%ld/comm", (long)pid);
	f = fopen(path, "r");
	if (!f)
		return;
	if (fgets(buf, size, f))
		buf[strcspn(buf, "\n")] = '\0';
	fclose(f);
	sanitize_str(buf);
}

static int cam_bar_published = -1;

/* The bar shows while any process holds any /dev/video* open, including
 * holders that predate startup (notification baseline does not apply). */
static void cam_update_bar_state(void)
{
	update_device_state(&cam_bar_published, "camera", n_holders > 0);
}

static void camera_notify(pid_t pid, const char *dev)
{
	char comm[256];
	char body[320];

	read_comm(pid, comm, sizeof(comm));
	printf("camera in use: %s pid=%ld device=%s\n",
	       comm, (long)pid, dev);
	fflush(stdout);
	snprintf(body, sizeof(body), "%s (pid %ld) opened %s",
		 comm, (long)pid, dev);
	notify_user("Camera", "Camera in use", body);
}

/* Diff current holders of `dev` against the seen set: new holders
 * notify at once (unless `silent`, used for the startup baseline),
 * vanished holders are forgotten so a later re-open notifies again.
 * Every holder counts immediately, named pipewire/wireplumber included:
 * their ~0.1 s startup probes therefore notify (and briefly light the
 * indicator) at login and after device re-enumeration, which is the
 * accepted trade-off for never missing a short activation. */
static void rescan_dev(const char *dev, bool silent)
{
	pid_t *current = NULL;
	size_t n_current = scan_holders(dev, &current);

	for (size_t i = 0; i < n_current; i++) {
		pid_t pid = current[i];
		if (holder_seen(pid, dev))
			continue;
		holder_add(pid, dev);
		if (!silent)
			camera_notify(pid, dev);
	}
	/* Forget holders that have closed `dev`. */
	for (size_t i = 0; i < n_holders;) {
		bool still = false;
		if (strcmp(holders[i].dev, dev) != 0) {
			i++;
			continue;
		}
		for (size_t j = 0; j < n_current; j++)
			if (current[j] == holders[i].pid)
				still = true;
		if (!still) {
			free(holders[i].dev);
			memmove(&holders[i], &holders[i + 1],
				(n_holders - i - 1) * sizeof(*holders));
			n_holders--;
		} else {
			i++;
		}
	}
	cam_update_bar_state();
	free(current);
}

enum { CAM_OPEN_CLOSE_MASK = IN_OPEN | IN_CLOSE_NOWRITE | IN_CLOSE_WRITE };

static bool watch_add_dev(const char *path)
{
	int wd;

	if (watch_by_path(path))
		return true;
	wd = inotify_add_watch(cam_inotify_fd, path, CAM_OPEN_CLOSE_MASK);
	if (wd < 0) {
		if (errno != ENOENT)
			fprintf(stderr, "inotify_add_watch %s: %s\n",
				path, strerror(errno));
		return false;
	}
	if (n_watches == watches_cap) {
		watches_cap = watches_cap ? watches_cap * 2 : 16;
		watches = xrealloc(watches, watches_cap * sizeof(*watches));
	}
	watches[n_watches].wd = wd;
	watches[n_watches].path = xstrdup(path);
	n_watches++;
	return true;
}

/* Add watches for every /dev/video* present. When `silent`, also seed
 * the seen set with current holders (startup baseline). */
static void watch_all_devs(bool silent)
{
	DIR *dev = opendir("/dev");
	struct dirent *de;

	if (!dev) {
		fprintf(stderr, "opendir /dev: %s\n", strerror(errno));
		return;
	}
	while ((de = readdir(dev)) != NULL) {
		char path[PATH_MAX];
		if (!is_video_name(de->d_name))
			continue;
		snprintf(path, sizeof(path), "/dev/%s", de->d_name);
		if (watch_add_dev(path) && silent)
			rescan_dev(path, true);
	}
	closedir(dev);
}

static int run_camera(void)
{
	char buf[64 * (sizeof(struct inotify_event) + NAME_MAX + 1)];

	cam_inotify_fd = inotify_init1(IN_CLOEXEC);
	if (cam_inotify_fd < 0) {
		fprintf(stderr, "inotify_init1: %s\n", strerror(errno));
		return 1;
	}
	/* Watch /dev itself only for hotplug create/delete, never for
	 * opens: /dev/null etc. would otherwise generate constant noise. */
	cam_devdir_wd = inotify_add_watch(cam_inotify_fd, "/dev",
		IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO);
	if (cam_devdir_wd < 0) {
		fprintf(stderr, "inotify_add_watch /dev: %s\n",
			strerror(errno));
		return 1;
	}
	if (n_watches == watches_cap) {
		watches_cap = 16;
		watches = xrealloc(watches, watches_cap * sizeof(*watches));
	}
	watches[n_watches].wd = cam_devdir_wd;
	watches[n_watches].path = NULL;
	n_watches++;

	watch_all_devs(true); /* silent baseline for initial devices */

	for (;;) {
		ssize_t len = read(cam_inotify_fd, buf, sizeof(buf));
		char **dirty = NULL;
		size_t n_dirty = 0, dirty_cap = 0;
		bool overflow = false;

		if (len < 0) {
			if (errno == EINTR)
				continue;
			fprintf(stderr, "read inotify: %s\n", strerror(errno));
			return 1;
		}
		/* First pass: structural events (hotplug, watch loss) and
		 * collect devices whose holder set may have changed. */
		for (ssize_t off = 0; off + (ssize_t)sizeof(struct inotify_event) <= len;) {
			const struct inotify_event *ev =
				(const struct inotify_event *)(buf + off);
			off += sizeof(*ev) + ev->len;

			if (ev->wd == -1 && (ev->mask & IN_Q_OVERFLOW)) {
				/* Events were dropped; holder state may
				 * be stale. Rescan everything below. */
				overflow = true;
				continue;
			}
			if (ev->wd == cam_devdir_wd) {
				char path[PATH_MAX];
				struct dev_watch *w;
				if (!ev->len || !is_video_name(ev->name))
					continue;
				snprintf(path, sizeof(path), "/dev/%s", ev->name);
				if (ev->mask & (IN_CREATE | IN_MOVED_TO)) {
					/* A device may be opened in the
					 * window before its watch lands;
					 * rescan reports any such holder. */
					if (watch_add_dev(path))
						rescan_dev(path, false);
				} else if (ev->mask & (IN_DELETE | IN_MOVED_FROM)) {
					w = watch_by_path(path);
					if (w) {
						inotify_rm_watch(cam_inotify_fd,
								 w->wd);
						/* IN_IGNORED follows and
						 * removes the entry. */
					}
					holders_forget_dev(path);
				}
				continue;
			}
			{
				struct dev_watch *w = watch_by_wd(ev->wd);
				const char *path;
				bool already = false;

				if (!w)
					continue;
				path = w->path;
				if (!path) /* the /dev directory watch */
					continue;
				if (ev->mask & IN_IGNORED) {
					holders_forget_dev(path);
					for (size_t i = 0; i < n_watches; i++)
						if (watches[i].wd == ev->wd) {
							watch_remove_at(i);
							break;
						}
					continue;
				}
				if (!(ev->mask & (IN_OPEN | IN_CLOSE_NOWRITE |
						  IN_CLOSE_WRITE)))
					continue;
				for (size_t i = 0; i < n_dirty; i++)
					if (strcmp(dirty[i], path) == 0)
						already = true;
				if (!already) {
					if (n_dirty == dirty_cap) {
						dirty_cap = dirty_cap ? dirty_cap * 2 : 8;
						dirty = xrealloc(dirty, dirty_cap * sizeof(*dirty));
					}
					/* Copy: the watch entry may be freed
					 * by a later IN_IGNORED in this batch. */
					dirty[n_dirty++] = xstrdup(path);
				}
			}
		}
		/* One /proc scan per changed device per batch. */
		for (size_t i = 0; i < n_dirty; i++) {
			rescan_dev(dirty[i], false);
			free(dirty[i]);
		}
		free(dirty);
		if (overflow) {
			fprintf(stderr, "inotify queue overflow; "
					"rescanning all video devices\n");
			watch_all_devs(false);
			for (size_t i = 0; i < n_watches; i++)
				if (watches[i].path)
					rescan_dev(watches[i].path, false);
		}
		/* Covers holder changes from watch loss / hotplug deletes
		 * above, which bypass rescan_dev. Deduped if unchanged. */
		cam_update_bar_state();
	}
}

/* Mangobar custom/devices exec: print the indicator text for currently
 * active devices, or nothing when both are idle (mangobar then renders
 * no module entry at all). Runs only at bar startup and on the signal
 * the watchers send after publishing a state change. Icons are the
 * Material Design microphone/camera glyphs from Nerd Fonts:
 * U+F036C (mic) and U+F0100 (camera). */
static int run_bar_status(void)
{
	bool mic = read_device_state("mic");
	bool cam = read_device_state("camera");

	if (mic && cam)
		puts("\U000F036C mic  \U000F0100 cam");
	else if (mic)
		puts("\U000F036C mic");
	else if (cam)
		puts("\U000F0100 cam");
	return 0;
}

int main(int argc, char **argv)
{
	setvbuf(stdout, NULL, _IOLBF, 0);
	/* notify_user() spawns notify-send children we never wait on;
	 * SIG_IGN for SIGCHLD auto-reaps them instead of accumulating one
	 * zombie per notification for the life of this long-running
	 * service. */
	signal(SIGCHLD, SIG_IGN);
	if (argc == 2 && strcmp(argv[1], "--mic") == 0)
		return run_mic();
	if (argc == 2 && strcmp(argv[1], "--camera") == 0)
		return run_camera();
	if (argc == 2 && strcmp(argv[1], "--bar-status") == 0)
		return run_bar_status();
	fprintf(stderr, "usage: %s --mic|--camera|--bar-status\n", argv[0]);
	return 2;
}
