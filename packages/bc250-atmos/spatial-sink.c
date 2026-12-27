/* spatial-sink: a 7.1.4 (or 7.1) output for every program, whose sound goes through an encoder and out bit-exact.
 *
 *   programs -> PipeWire sink "atmos" (12 ch float, 48 kHz) -> ring -> encoder process (pipes) -> HDMI or a file
 *
 * The output sets the pace (HDMI has its own clock); the sink's resampler follows it, so nothing runs empty or over.
 * The encoder is any program that reads 480-frame blocks of float32 on stdin and answers each with BYTES bytes.
 *
 * --layout 714|71      channels of the sink (default 714)
 * --encoder "CMD"      without it the float blocks go out unchanged
 * --out file:PATH      paced by the computer's clock, --ppm N makes that clock wrong by N ppm (tests)
 * --out alsa:DEVICE    192 kHz 8 ch S16 (needs --encoder)
 * --latency MS         HDMI buffer (default 40)
 * --watch PATH         an ELD file of the kernel (/proc/asound/card0/eld#0.0): stop with code 3 when the receiver is gone for 2 s
 * --keep-file PATH     test: hex mask of the channels to let through, read while it runs
 * --dump-in PATH       also save what the encoder gets
 * --period MS          HDMI wakes us every MS (default 10, one block); with file: = model of such a buffer
 * --target FRAMES      sound kept ready in the ring (default: follows the size of the deliveries)
 * --events yes         one line for every gap and every loss, with the reason
 * --seconds N          stop after N seconds;  --name NAME  name of the sink
 */
#define _GNU_SOURCE
#include <alsa/asoundlib.h>
#include <math.h>
#include <poll.h>
#include <pipewire/pipewire.h>
#include <signal.h>
#include <spa/param/audio/format-utils.h>
#include <spa/param/latency-utils.h>
#include <spa/utils/result.h>
#include <spa/utils/ringbuffer.h>
#include <stdatomic.h>
#include <sys/wait.h>
#include <time.h>

#define BLOCK 480
#define RING 16384 /* frames, power of two */
#define OUT_BYTES 30720 /* encoded bytes per block */
#define AHEAD 4 /* blocks the output may hold */

static struct {
	struct pw_thread_loop *loop;
	struct pw_stream *stream;
	int nch, to_enc, from_enc;
	const char *encoder, *out, *dump;
	double ppm, seconds;
	int latency_ms, target, events;
	double period_ms, sim_written;
	_Atomic double last_in; atomic_uint last_n, max_n; unsigned largest;
	const char *keep_file, *watch;
	double limited; /* lowest gain of the limiter */
	unsigned keep;
	unsigned long underruns;
	float ring_data[RING * 12];
	struct spa_ringbuffer ring;
	atomic_ulong over;
	atomic_int streaming;
	FILE *file, *dumpf;
	snd_pcm_t *pcm;
} g;
static volatile sig_atomic_t quit;
static void on_signal(int s) { (void)s; quit = 1; }

static void on_process(void *data)
{
	(void)data;
	struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); atomic_store(&g.last_in, t.tv_sec + t.tv_nsec * 1e-9);
	struct pw_buffer *b = pw_stream_dequeue_buffer(g.stream);
	if (!b) return;
	struct spa_data *d = &b->buffer->datas[0];
	uint32_t stride = sizeof(float) * g.nch, idx;
	if (d->data && d->chunk->size) {
		uint32_t off = SPA_MIN(d->chunk->offset, d->maxsize), n = SPA_MIN(d->chunk->size, d->maxsize - off) / stride;
		int32_t fill = spa_ringbuffer_get_write_index(&g.ring, &idx);
		atomic_store(&g.last_n, n); if (n > atomic_load(&g.max_n)) atomic_store(&g.max_n, n); if (n > g.largest) g.largest = n;
		if (fill < 0 || fill + n > RING) atomic_fetch_add(&g.over, n);
		else {
			spa_ringbuffer_write_data(&g.ring, g.ring_data, RING * stride, (idx % RING) * stride, SPA_PTROFF(d->data, off, void), n * stride);
			spa_ringbuffer_write_update(&g.ring, idx + n);
		}
	}
	pw_stream_queue_buffer(g.stream, b);
}
static void on_state(void *data, enum pw_stream_state old, enum pw_stream_state state, const char *error)
{
	(void)data; (void)old;
	atomic_store(&g.streaming, state == PW_STREAM_STATE_STREAMING);
	fprintf(stderr, "sink: %s%s%s\n", pw_stream_state_as_string(state), error ? ": " : "", error ? error : "");
	if (state == PW_STREAM_STATE_ERROR) quit = 1;
}
/* Tells programs how late their sound comes out, so that a player can keep the picture in step. */
static void tell_latency(void)
{
	uint8_t buf[1024]; struct spa_pod_builder b = SPA_POD_BUILDER_INIT(buf, sizeof buf);
	struct spa_process_latency_info own = {.ns = (int64_t)((1200.0 + 2 * BLOCK) / 48000 * 1e9) + (g.pcm || g.period_ms > 0 ? g.latency_ms : AHEAD * 10) * 1000000LL}; /* ring, limiter + encoder, HDMI buffer */
	struct spa_latency_info in = SPA_LATENCY_INFO(SPA_DIRECTION_INPUT); spa_process_latency_info_add(&own, &in);
	const struct spa_pod *params[] = {spa_latency_build(&b, SPA_PARAM_Latency, &in), spa_process_latency_build(&b, SPA_PARAM_ProcessLatency, &own)};
	pw_stream_update_params(g.stream, params, 2);
}
static void on_param(void *data, uint32_t id, const struct spa_pod *param)
{
	(void)data;
	if (id == SPA_PARAM_Format && param) tell_latency();
}
static const struct pw_stream_events events = {PW_VERSION_STREAM_EVENTS, .param_changed = on_param, .process = on_process, .state_changed = on_state};

static int start_encoder(void)
{
	int in[2], out[2];
	if (pipe2(in, O_CLOEXEC) || pipe2(out, O_CLOEXEC)) return -1;
	pid_t p = fork();
	if (p == 0) {
		dup2(in[0], 0); dup2(out[1], 1);
		execl("/bin/sh", "sh", "-c", g.encoder, (char *)NULL);
		_exit(127);
	}
	close(in[0]); close(out[1]); g.to_enc = in[1]; g.from_enc = out[0];
	return p;
}
static int wait_ms = 15000;
static bool all(int fd, void *p, size_t n, bool wr)
{
	for (size_t o = 0; o < n;) {
		struct pollfd w = {fd, wr ? POLLOUT : POLLIN, 0};
		if (poll(&w, 1, wait_ms) == 0) { fprintf(stderr, "the encoder does not answer (wrong block size?)\n"); return false; }
		ssize_t r = wr ? write(fd, (char *)p + o, n - o) : read(fd, (char *)p + o, n - o);
		if (r < 0 && errno == EINTR && !quit) continue;
		if (r <= 0) return false;
		o += r;
	}
	return true;
}
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }

/* Fills the HDMI buffer with silence up to one period, so that it starts at once and the ring is not drained to fill it. */
static bool prefill(void)
{
	static const int16_t none[1920 * 8]; snd_pcm_uframes_t size, per;
	if (snd_pcm_get_params(g.pcm, &size, &per) < 0) return false;
	for (snd_pcm_uframes_t left = size - per; left > 0;) {
		snd_pcm_sframes_t r = snd_pcm_writei(g.pcm, none, SPA_MIN(left, 1920u));
		if (r < 0) return false;
		left -= r;
	}
	return true;
}
static bool output(const void *p, size_t n, unsigned long block, double *t0)
{
	if (g.pcm) {
		snd_pcm_sframes_t left = n / 16; const char *c = p;
		while (left > 0) {
			snd_pcm_sframes_t r = snd_pcm_writei(g.pcm, c, left);
			if (r < 0) { g.underruns++; time_t t = time(NULL); char c_[16]; strftime(c_, sizeof c_, "%T", localtime(&t)); fprintf(stderr, "%s HDMI: %s\n", c_, snd_strerror(r)); if (snd_pcm_recover(g.pcm, r, 1) < 0 || !prefill()) return false; continue; }
			left -= r; c += r * 16;
		}
		return true;
	}
	if (g.period_ms > 0) { /* a model of the HDMI buffer: wakes the writer only when a whole period is free */
		double size = g.latency_ms * 1e-3, left = BLOCK / 48000.0, speed = 1 + g.ppm * 1e-6;
		if (block == 0) { *t0 = now(); g.sim_written = 0; }
		while (left > 1e-9) {
			double played = (now() - *t0) * speed, room = size - (g.sim_written - played);
			if (room > size) { g.underruns++; fprintf(stderr, "model: underrun\n"); g.sim_written = played; room = size; }
			if (room < 1e-6) { double w = (g.period_ms * 1e-3 - room) / speed; nanosleep(&(struct timespec){0, (long)(w * 1e9)}, NULL); continue; }
			double x = SPA_MIN(room, left); left -= x; g.sim_written += x;
		}
		return fwrite(p, 1, n, g.file) == n;
	}
	double period = BLOCK / 48000.0 / (1 + g.ppm * 1e-6), due = *t0 + ((double)block - AHEAD) * period, wait = due - now();
	if (wait > 0) nanosleep(&(struct timespec){(time_t)wait, (long)((wait - (time_t)wait) * 1e9)}, NULL);
	return fwrite(p, 1, n, g.file) == n;
}

/* Loud peaks (bed + ceiling, several programs): the gain goes down before the peak comes, one block ahead, alike on all channels, and back up slowly. */
#define LIMIT 0.98f
static float peak(const float *x) { float m = 0; for (int i = 0; i < BLOCK * g.nch; i++) { float v = fabsf(x[i]); if (v > m) m = v; } return m; }
static void limit(float *x)
{
	static float held[BLOCK * 12]; static float gain = 1, held_need = 1; /* gain: at the start of the held block */
	float pk = peak(x), need = pk > LIMIT ? LIMIT / pk : 1.0f, to = SPA_MIN(SPA_MIN(need, held_need), SPA_MIN(1.0f, gain * 1.02f));
	float from = SPA_MIN(gain, held_need), next[BLOCK * 12];
	memcpy(next, x, sizeof(float) * BLOCK * g.nch);
	if (from == 1 && to == 1) memcpy(x, held, sizeof(float) * BLOCK * g.nch);
	else for (int i = 0; i < BLOCK; i++) { float k = from + (to - from) * i / BLOCK; for (int c = 0; c < g.nch; c++) x[i * g.nch + c] = held[i * g.nch + c] * k; }
	memcpy(held, next, sizeof(float) * BLOCK * g.nch);
	g.limited = SPA_MIN(g.limited, to); gain = to; held_need = need;
}
/* Is the receiver there? An empty or unreadable ELD counts as gone. */
static bool present(void)
{
	char line[128]; bool p = false, v = false; FILE *f = fopen(g.watch, "r"); if (!f) return false;
	while (fgets(line, sizeof line, f)) { int n; if (sscanf(line, "monitor_present %d", &n) == 1) p = n; if (sscanf(line, "eld_valid %d", &n) == 1) v = n; }
	fclose(f); return p && v;
}

static int run(void)
{
	static float in[BLOCK * 12]; static uint8_t out[OUT_BYTES];
	const uint32_t stride = sizeof(float) * g.nch; double target = g.target ? g.target : 1200;
	double smooth = target, integral = 0, t0 = now(), start = t0; unsigned long blocks = 0, gaps = 0; bool primed = false;
	double lo = 1e9, hi = 0, slowest = 0, rate = 1, last = t0, longest = 0, window = t0; unsigned earlier = 0; int gone = 0; unsigned long lost = 0;
	while (!quit && (g.seconds <= 0 || now() - start < g.seconds)) {
		uint32_t idx; int32_t fill = spa_ringbuffer_get_read_index(&g.ring, &idx);
		memset(in, 0, sizeof in);
		double t = now(), since = t - last; last = t; if (blocks > 300) longest = SPA_MAX(longest, since);
		if (g.events) {
			unsigned long o = atomic_load(&g.over);
			if (o != lost) { fprintf(stderr, "LOST %lu at %.3f s: ring %d, our last round %.1f ms\n", o - lost, t - start, fill, since * 1e3); lost = o; }
			if (primed && fill < BLOCK) fprintf(stderr, "GAP at %.3f s: ring %d, our last round %.1f ms, last sound came %.1f ms ago (%u frames)\n", t - start, fill, since * 1e3, (t - atomic_load(&g.last_in)) * 1e3, atomic_load(&g.last_n));
		}
		/* The ring swings by half a delivery plus half a block around the target; at the lowest point one block and 10 ms must be left. */
		if (!g.target) {
			if (t - window > 10) { window = t; earlier = atomic_exchange(&g.max_n, 0); } /* the largest of the last 10 to 20 s: a single large one is forgotten */
			target = 1200 + SPA_MIN(SPA_MAX(atomic_load(&g.max_n), earlier), 4096u) / 2.0;
		}
		if (!g.target && primed && fill > target + 4 * BLOCK + atomic_load(&g.max_n)) { /* we were held up: drop the old sound once, instead of staying late */
			uint32_t skip = fill - (uint32_t)target; atomic_fetch_add(&g.over, skip); spa_ringbuffer_read_update(&g.ring, idx + skip);
			spa_ringbuffer_get_read_index(&g.ring, &idx); fill = target; smooth = target;
		}
		if (!atomic_load(&g.streaming)) { primed = false; if (fill > 0) spa_ringbuffer_read_update(&g.ring, idx + fill); }
		else if (!primed) {
			if (fill >= target) { /* start exactly on target */
				uint32_t skip = fill - (uint32_t)target; spa_ringbuffer_read_update(&g.ring, idx + skip);
				primed = true; smooth = target; spa_ringbuffer_get_read_index(&g.ring, &idx); fill = target;
			}
		}
		if (primed) {
			if (fill < BLOCK) { gaps++; primed = false; }
			else {
				spa_ringbuffer_read_data(&g.ring, g.ring_data, RING * stride, (idx % RING) * stride, in, BLOCK * stride);
				spa_ringbuffer_read_update(&g.ring, idx + BLOCK);
				smooth += (fill - smooth) * 0.02;
				double err = (smooth - target) / 48000.0; integral = SPA_CLAMPD(integral + err * 0.01 * 0.05, -0.002, 0.002);
				rate = 1 + SPA_CLAMPD(err * 0.3 + integral, -0.005, 0.005);
				if (blocks % 10 == 0) { pw_thread_loop_lock(g.loop); pw_stream_set_rate(g.stream, 1 / rate); pw_thread_loop_unlock(g.loop); }
				if (blocks > 300) { lo = SPA_MIN(lo, fill); hi = SPA_MAX(hi, fill); }
			}
		}
		if (g.keep_file && blocks % 20 == 0) { /* test switch: which channels are let through, changeable while it runs */
			unsigned m = 0xffff; FILE *k = fopen(g.keep_file, "r");
			if (k) { if (fscanf(k, "%x", &m) != 1) m = 0xffff; fclose(k); }
			g.keep = m;
		}
		if (g.keep_file)
			for (int c = 0; c < g.nch; c++)
				if (!(g.keep >> c & 1)) for (int i = 0; i < BLOCK; i++) in[i * g.nch + c] = 0;
		limit(in);
		if (g.watch && blocks % 50 == 0) { if (present()) gone = 0; else if (++gone > 4) { fprintf(stderr, "the receiver is gone\n"); return 3; } }
		if (g.dumpf) fwrite(in, stride, BLOCK, g.dumpf);
		if (g.encoder) {
			double a = now();
			if (!all(g.to_enc, in, BLOCK * stride, true) || !all(g.from_enc, out, OUT_BYTES, false)) { fprintf(stderr, "the encoder stopped\n"); return 1; }
			if (blocks > 5) slowest = SPA_MAX(slowest, now() - a);
			else if (!g.pcm) t0 = now() - (double)blocks * BLOCK / 48000.0;
		}
		if (!output(g.encoder ? (void *)out : (void *)in, g.encoder ? OUT_BYTES : BLOCK * stride, blocks, &t0)) return 1;
		blocks++;
	}
	fprintf(stderr, "%lu blocks, %lu gaps, %lu frames lost, ring %.0f to %.0f frames, slowest encoder block %.1f ms, rate %+.0f ppm, longest round %.1f ms, largest delivery %u frames, %lu underruns, limiter down to %.2f\n",
		blocks, gaps, atomic_load(&g.over), lo, hi, slowest * 1e3, (rate - 1) * 1e6, longest * 1e3, g.largest, g.underruns, g.limited);
	return 0;
}

int main(int argc, char **argv)
{
	static const uint32_t p714[] = {SPA_AUDIO_CHANNEL_FL, SPA_AUDIO_CHANNEL_FR, SPA_AUDIO_CHANNEL_FC, SPA_AUDIO_CHANNEL_LFE, SPA_AUDIO_CHANNEL_SL, SPA_AUDIO_CHANNEL_SR,
		SPA_AUDIO_CHANNEL_RL, SPA_AUDIO_CHANNEL_RR, SPA_AUDIO_CHANNEL_TFL, SPA_AUDIO_CHANNEL_TFR, SPA_AUDIO_CHANNEL_TRL, SPA_AUDIO_CHANNEL_TRR};
	const char *name = "atmos"; g.nch = 12; g.latency_ms = 40; g.limited = 1;
	for (int i = 1; i + 1 < argc; i += 2) {
		const char *a = argv[i], *v = argv[i + 1];
		if (!strcmp(a, "--layout")) g.nch = strcmp(v, "71") ? 12 : 8;
		else if (!strcmp(a, "--encoder")) g.encoder = v;
		else if (!strcmp(a, "--out")) g.out = v;
		else if (!strcmp(a, "--ppm")) g.ppm = atof(v);
		else if (!strcmp(a, "--seconds")) g.seconds = atof(v);
		else if (!strcmp(a, "--dump-in")) g.dump = v;
		else if (!strcmp(a, "--latency")) g.latency_ms = atoi(v);
		else if (!strcmp(a, "--period")) g.period_ms = atof(v);
		else if (!strcmp(a, "--target")) g.target = atoi(v);
		else if (!strcmp(a, "--events")) g.events = 1;
		else if (!strcmp(a, "--watch")) g.watch = v;
		else if (!strcmp(a, "--keep-file")) g.keep_file = v;
		else if (!strcmp(a, "--name")) name = v;
		else { fprintf(stderr, "unknown option %s\n", a); return 2; }
	}
	if (g.period_ms <= 0 && g.out && !strncmp(g.out, "alsa:", 5)) g.period_ms = 10;
	if (!g.out) { fprintf(stderr, "--out is missing\n"); return 2; }
	signal(SIGINT, on_signal); signal(SIGTERM, on_signal); signal(SIGPIPE, SIG_IGN);
	if (g.dump && !(g.dumpf = fopen(g.dump, "wb"))) { perror(g.dump); return 1; }
	if (!strncmp(g.out, "file:", 5)) { if (!(g.file = fopen(g.out + 5, "wb"))) { perror(g.out + 5); return 1; } }
	else if (!strncmp(g.out, "alsa:", 5) && g.encoder) {
		int e = snd_pcm_open(&g.pcm, g.out + 5, SND_PCM_STREAM_PLAYBACK, 0);
		if (!e) { /* the period decides how often HDMI lets us write: one block, so we never take several at once */
			snd_pcm_hw_params_t *hw; snd_pcm_hw_params_alloca(&hw); snd_pcm_sw_params_t *sw; snd_pcm_sw_params_alloca(&sw);
			snd_pcm_uframes_t per = (snd_pcm_uframes_t)(g.period_ms * 192), size = (snd_pcm_uframes_t)g.latency_ms * 192; int dir = 0;
			if ((e = snd_pcm_hw_params_any(g.pcm, hw)) >= 0 && !(e = snd_pcm_hw_params_set_rate_resample(g.pcm, hw, 0))
			    && !(e = snd_pcm_hw_params_set_access(g.pcm, hw, SND_PCM_ACCESS_RW_INTERLEAVED)) && !(e = snd_pcm_hw_params_set_format(g.pcm, hw, SND_PCM_FORMAT_S16_LE))
			    && !(e = snd_pcm_hw_params_set_channels(g.pcm, hw, 8)) && !(e = snd_pcm_hw_params_set_rate(g.pcm, hw, 192000, 0))
			    && !(e = snd_pcm_hw_params_set_period_size_near(g.pcm, hw, &per, &dir)) && !(e = snd_pcm_hw_params_set_buffer_size_near(g.pcm, hw, &size))
			    && !(e = snd_pcm_hw_params(g.pcm, hw)) && !(e = snd_pcm_sw_params_current(g.pcm, sw))
			    && !(e = snd_pcm_sw_params_set_start_threshold(g.pcm, sw, size - per)) && !(e = snd_pcm_sw_params_set_avail_min(g.pcm, sw, per)))
				e = snd_pcm_sw_params(g.pcm, sw);
			fprintf(stderr, "sink: HDMI buffer %.1f ms, period %.1f ms\n", size / 192.0, per / 192.0);
		}
		if (e) { fprintf(stderr, "HDMI: %s\n", snd_strerror(e)); return 1; }
	} else { fprintf(stderr, "--out: file:PATH, or alsa:DEVICE with --encoder\n"); return 2; }
	pid_t enc = 0;
	if (g.encoder && (enc = start_encoder()) < 0) { perror("encoder"); return 1; }
	if (g.encoder) { /* one silent block first: the output appears only when the encoder is ready (its first start ever can take a while) */
		static float none[BLOCK * 12]; static uint8_t drop[OUT_BYTES]; double a = now(); wait_ms = 90000;
		if (!all(g.to_enc, none, BLOCK * sizeof(float) * g.nch, true) || !all(g.from_enc, drop, OUT_BYTES, false)) { fprintf(stderr, "the encoder does not start\n"); kill(enc, SIGTERM); return 1; }
		wait_ms = 2000; fprintf(stderr, "sink: encoder ready after %.1f s\n", now() - a);
	}
	pw_init(NULL, NULL);
	g.loop = pw_thread_loop_new("spatial-sink", NULL);
	g.stream = pw_stream_new_simple(pw_thread_loop_get_loop(g.loop), name, pw_properties_new(
		PW_KEY_MEDIA_TYPE, "Audio", PW_KEY_MEDIA_CLASS, "Audio/Sink", PW_KEY_NODE_NAME, name,
		PW_KEY_NODE_DESCRIPTION, g.nch == 12 ? "Atmos 7.1.4" : "7.1", PW_KEY_NODE_VIRTUAL, "true",
		PW_KEY_PRIORITY_SESSION, "1", /* never the default by itself */
		PW_KEY_NODE_LATENCY, "480/48000", NULL), &events, NULL);
	uint8_t buf[1024]; struct spa_pod_builder b = SPA_POD_BUILDER_INIT(buf, sizeof buf);
	struct spa_audio_info_raw info = {.format = SPA_AUDIO_FORMAT_F32, .rate = 48000, .channels = g.nch};
	memcpy(info.position, p714, g.nch * sizeof(uint32_t)); /* the first 8 are 7.1 */
	const struct spa_pod *params[] = {spa_format_audio_raw_build(&b, SPA_PARAM_EnumFormat, &info)};
	int r = pw_stream_connect(g.stream, PW_DIRECTION_INPUT, PW_ID_ANY, PW_STREAM_FLAG_MAP_BUFFERS | PW_STREAM_FLAG_RT_PROCESS, params, 1);
	if (r < 0) { fprintf(stderr, "PipeWire: %s\n", spa_strerror(r)); return 1; }
	if (g.pcm && !prefill()) { fprintf(stderr, "HDMI does not take sound\n"); return 1; }
	pw_thread_loop_start(g.loop);
	r = run();
	pw_thread_loop_stop(g.loop); pw_stream_destroy(g.stream); pw_thread_loop_destroy(g.loop);
	if (g.pcm) { snd_pcm_drop(g.pcm); snd_pcm_close(g.pcm); }
	if (g.file) fclose(g.file);
	if (g.dumpf) fclose(g.dumpf);
	if (enc > 0) { /* it ends by itself when its input closes; one that hangs is stopped, or the service would never start again */
		close(g.to_enc); close(g.from_enc);
		for (int i = 0; i < 20 && waitpid(enc, NULL, WNOHANG) == 0; i++) {
			if (i == 19) { kill(enc, SIGKILL); waitpid(enc, NULL, 0); }
			else nanosleep(&(struct timespec){0, 50000000}, NULL);
		}
	}
	return r;
}
