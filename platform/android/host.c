#include <android/log.h>
#include <android/native_activity.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "sokol/sokol_app.h"

extern sapp_desc soluna_android_main(int argc, char **argv);

static void *log_to_android(void *arg) {
	FILE *input = arg;
	char line[4096];
	while (fgets(line, sizeof(line), input)) {
		__android_log_write(ANDROID_LOG_INFO, "PVZ", line);
	}
	fclose(input);
	return NULL;
}

static void redirect_logs(void) {
	int fds[2];
	if (pipe(fds) != 0) {
		return;
	}
	FILE *input = fdopen(fds[0], "r");
	pthread_t thread;
	if (input && pthread_create(&thread, NULL, log_to_android, input) == 0) {
		pthread_detach(thread);
		dup2(fds[1], STDOUT_FILENO);
		dup2(fds[1], STDERR_FILENO);
		setvbuf(stdout, NULL, _IOLBF, 0);
		setvbuf(stderr, NULL, _IOLBF, 0);
	} else if (input) {
		fclose(input);
	} else {
		close(fds[0]);
	}
	close(fds[1]);
}

static char *activity_arg(ANativeActivity *activity, const char *method, const char *prefix, const char *suffix) {
	JNIEnv *env = activity->env;
	jclass klass = (*env)->GetObjectClass(env, activity->clazz);
	jmethodID id = (*env)->GetMethodID(env, klass, method, "()Ljava/lang/String;");
	jstring value = id ? (*env)->CallObjectMethod(env, activity->clazz, id) : NULL;
	char *result = NULL;
	if (value) {
		const char *utf8 = (*env)->GetStringUTFChars(env, value, NULL);
		if (utf8) {
			asprintf(&result, "%s%s%s", prefix, utf8, suffix);
			(*env)->ReleaseStringUTFChars(env, value, utf8);
		}
		(*env)->DeleteLocalRef(env, value);
	}
	(*env)->DeleteLocalRef(env, klass);
	return result;
}

sapp_desc sokol_main(int argc, char **argv) {
	(void)argc;
	(void)argv;
	redirect_logs();
	ANativeActivity *activity = (ANativeActivity *)sapp_android_get_native_activity();
	// Soluna 从 APK 根读取游戏文件。工作目录只存存档和 TLS CA。
	char *zip = activity_arg(activity, "getPackageCodePath", "zipfile=", "");
	char *cpath = activity_arg(activity, "nativeLibraryDirectory", "cpath=", "/lib?.so");
	if (!zip || !cpath || chdir(activity->internalDataPath) != 0 || setenv("PVZ_TLS_CA", "cacert.pem", 1) != 0) {
		__android_log_write(ANDROID_LOG_FATAL, "PVZ", "无法初始化 APK 资源或存档目录");
		abort();
	}
	char *args[] = {"pvz", zip, cpath, NULL};
	sapp_desc game = soluna_android_main(3, args);
	free(zip);
	free(cpath);
	return game;
}

void soluna_android_open_url(const char *url) {
	ANativeActivity *activity = (ANativeActivity *)sapp_android_get_native_activity();
	JavaVM *vm = activity->vm;
	JNIEnv *env = NULL;
	jint status = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
	if (status == JNI_EDETACHED && (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) {
		return;
	}
	if (env) {
		jclass klass = (*env)->GetObjectClass(env, activity->clazz);
		jmethodID open = (*env)->GetMethodID(env, klass, "openUrl", "(Ljava/lang/String;)V");
		jstring value = (*env)->NewStringUTF(env, url);
		if (open && value) {
			(*env)->CallVoidMethod(env, activity->clazz, open, value);
		}
		(*env)->DeleteLocalRef(env, value);
		(*env)->DeleteLocalRef(env, klass);
	}
	if (status == JNI_EDETACHED) {
		(*vm)->DetachCurrentThread(vm);
	}
}
