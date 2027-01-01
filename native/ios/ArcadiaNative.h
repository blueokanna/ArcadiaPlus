#ifndef ARCADIA_NATIVE_H
#define ARCADIA_NATIVE_H

#include <stdbool.h>
#include <stdint.h>

typedef struct ArcadiaAppHandle ArcadiaAppHandle;
typedef struct ArcadiaCanvasHandle ArcadiaCanvasHandle;

ArcadiaAppHandle *arcadia_app_open(const char *path, uint64_t key, void (*wake)(uint64_t));
void arcadia_app_close(ArcadiaAppHandle *app);
int32_t arcadia_app_poll(ArcadiaAppHandle *app);
bool arcadia_app_dark(const ArcadiaAppHandle *app);
bool arcadia_app_back(ArcadiaAppHandle *app);
int32_t arcadia_app_input(ArcadiaAppHandle *app, int32_t kind, float x, float y);
char *arcadia_app_semantics(const ArcadiaAppHandle *app);
void arcadia_string_free(char *text);
int32_t arcadia_app_action(ArcadiaAppHandle *app, const char *token);
char *arcadia_app_take_clipboard(ArcadiaAppHandle *app);
void arcadia_app_environment(ArcadiaAppHandle *app, bool dark, bool reduced, const char *locale);
void arcadia_app_import(ArcadiaAppHandle *app, int32_t fd, const char *name);
void arcadia_app_import_subscription(ArcadiaAppHandle *app, const char *url);
void arcadia_app_import_clipboard(ArcadiaAppHandle *app, const char *text);
void arcadia_app_scan_qr(ArcadiaAppHandle *app, const char *text);

ArcadiaCanvasHandle *arcadia_ios_canvas_open(const ArcadiaAppHandle *app, void *layer);
void arcadia_ios_canvas_close(ArcadiaCanvasHandle *canvas);
void arcadia_ios_canvas_suspend(ArcadiaCanvasHandle *canvas);
int32_t arcadia_ios_canvas_frame(ArcadiaCanvasHandle *canvas, uint32_t width, uint32_t height, float scale,
                                 float left, float top, float right, float bottom);

#endif
