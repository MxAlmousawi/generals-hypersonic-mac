/*
 * Hypersonic @feature (D-330) the program macOS starts for "Generals Hypersonic.app".
 *
 * The app used to start with a shell script. macOS gives its folder permissions to programs, not to scripts: started from
 * the icon, the app could be refused the player's Documents or Downloads folder without a question, and the game was
 * "not found". This small program is the app for macOS. It runs Resources/start.sh (finds the game folders, prepares the
 * environment) and then becomes the game: exec, so the game keeps the process that macOS started.
 *
 * start.sh writes its result to a file, every entry ends with a zero byte:
 *   working folder, number of arguments, the arguments, then NAME=value for the whole environment.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

extern char **environ;

static int fail(const char *what)
{
	fprintf(stderr, "Hypersonic start: %s: %s\n", what, strerror(errno));
	return 1;
}

/* the app's Contents folder: this program lies in Contents/MacOS */
static int find_contents(char *out, size_t size)
{
	char path[PATH_MAX], real[PATH_MAX];
#ifdef __APPLE__
	uint32_t length = sizeof(path);
	if (_NSGetExecutablePath(path, &length) != 0)
		return 0;
#else
	ssize_t length = readlink("/proc/self/exe", path, sizeof(path) - 1);
	if (length <= 0)
		return 0;
	path[length] = 0;
#endif
	if (!realpath(path, real))
		return 0;
	for (int i = 0; i < 2; ++i) {
		char *slash = strrchr(real, '/');
		if (!slash)
			return 0;
		*slash = 0;
	}
	return snprintf(out, size, "%s", real) < (int)size;
}

static char *read_all(int fd, size_t *size)
{
	size_t used = 0, room = 65536;
	char *data = malloc(room + 1);
	ssize_t got;
	if (!data || lseek(fd, 0, SEEK_SET) != 0)
		return NULL;
	while ((got = read(fd, data + used, room - used)) != 0) {
		if (got < 0) {
			if (errno == EINTR)
				continue;
			return NULL;
		}
		used += (size_t)got;
		if (used == room) {
			room *= 2;
			data = realloc(data, room + 1);
			if (!data)
				return NULL;
		}
	}
	data[used] = 0;
	*size = used;
	return data;
}

/* the game's output goes through a filter to last_start.txt and on to our own output; the filter is not the game's child */
static void start_log(const char *log)
{
	int ends[2];
	if (pipe(ends) != 0)
		return;
	pid_t pid = fork();
	if (pid == 0) {
		if (fork() != 0)
			_exit(0);
		dup2(ends[0], STDIN_FILENO);
		close(ends[0]);
		close(ends[1]);
		execl("/bin/bash", "bash", "-c",
			"grep --line-buffered -v -e 'Unimplemented render state D3DRS_PATCHSEGMENTS' -e 'No accelerated colorspace conversion' | tee -a \"$0\"",
			log, (char *)NULL);
		_exit(127);
	}
	close(ends[0]);
	if (pid > 0) {
		while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
		dup2(ends[1], STDOUT_FILENO);
		dup2(ends[1], STDERR_FILENO);
	}
	close(ends[1]);
}

int main(int argc, char **argv)
{
	char contents[PATH_MAX], script[PATH_MAX + 32], game[PATH_MAX + 64], result[PATH_MAX], self[32];
	if (!find_contents(contents, sizeof(contents)))
		return fail("the app folder was not found");
	snprintf(script, sizeof(script), "%s/Resources/start.sh", contents);
	snprintf(game, sizeof(game), "%s/Resources/bin/GeneralsHypersonic", contents);
	snprintf(self, sizeof(self), "%ld", (long)getpid());

	const char *temp = getenv("TMPDIR");
	snprintf(result, sizeof(result), "%s/hypersonic-start.XXXXXX", temp && *temp ? temp : "/tmp");
	int fd = mkstemp(result);
	if (fd < 0)
		return fail("no temporary file");
	fcntl(fd, F_SETFD, FD_CLOEXEC);

	char **args = calloc((size_t)argc + 5, sizeof(char *));
	if (!args)
		return fail("memory");
	args[0] = "bash";
	args[1] = script;
	args[2] = result;
	args[3] = self;
	for (int i = 1; i < argc; ++i)
		args[3 + i] = argv[i];

	pid_t pid = fork();
	if (pid == 0) {
		execv("/bin/bash", args);
		_exit(127);
	}
	int status = -1;
	if (pid > 0)
		while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
	size_t size = 0;
	char *data = (pid > 0 && WIFEXITED(status) && WEXITSTATUS(status) == 0) ? read_all(fd, &size) : NULL;
	unlink(result);
	close(fd);
	if (!data)
		return pid > 0 && WIFEXITED(status) && WEXITSTATUS(status) != 0 ? WEXITSTATUS(status) : 1;

	/* split at the zero bytes */
	size_t count = 0;
	for (size_t i = 0; i < size; ++i)
		count += data[i] == 0;
	char **entry = calloc(count + 1, sizeof(char *));
	if (!entry || count < 2)
		return fail("start.sh gave no result");
	char *at = data;
	for (size_t i = 0; i < count; ++i) {
		entry[i] = at;
		at += strlen(at) + 1;
	}
	long given = strtol(entry[1], NULL, 10);
	if (given < 0 || (size_t)given > count - 2)
		return fail("start.sh gave a wrong result");

	char **game_args = calloc((size_t)given + 2, sizeof(char *));
	if (!game_args)
		return fail("memory");
	game_args[0] = game;
	memcpy(game_args + 1, entry + 2, (size_t)given * sizeof(char *));
	char **game_env = entry + 2 + given;	/* ends with the zero pointer from calloc */

	const char *log = NULL;
	for (char **e = game_env; *e; ++e)
		if (strncmp(*e, "HYPERSONIC_LOG=", 15) == 0)
			log = *e + 15;

	if (entry[0][0] && chdir(entry[0]) != 0)
		return fail(entry[0]);
	if (log && *log)
		start_log(log);
	execve(game, game_args, game_env);
	return fail(game);
}
