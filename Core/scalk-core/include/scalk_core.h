#ifndef SCALK_CORE_H
#define SCALK_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ScalkEngine ScalkEngine;

ScalkEngine *scalk_engine_new(void);
void scalk_engine_free(ScalkEngine *eng);
void scalk_engine_reset(ScalkEngine *eng);
void scalk_engine_configure(
    ScalkEngine *eng,
    bool exact_mode,
    bool deg_mode,
    uint32_t display_digits,
    uint8_t format_mode,
    bool pretty_units
);

char *scalk_eval_json(ScalkEngine *eng, const char *expr);
char *scalk_eval_preview_json(ScalkEngine *eng, const char *expr);
char *scalk_eval_buffer_json(ScalkEngine *eng, const char *buffer);
char *scalk_list_user_bindings_json(ScalkEngine *eng);
size_t scalk_sample_fn_f64(
    ScalkEngine *eng,
    const char *expr,
    const char *var_name,
    double x_min,
    double x_max,
    size_t count,
    double *out_y
);
char *scalk_analyze_fn_json(
    ScalkEngine *engine,
    const char *expr,
    const char *var,
    double x_min,
    double x_max,
    size_t sample_count
);
char *scalk_analyze_fn_opts_json(
    ScalkEngine *engine,
    const char *expr,
    const char *var,
    double x_min,
    double x_max,
    size_t sample_count,
    bool include_integral,
    bool include_deriv
);
bool scalk_set_fx_rates_json(ScalkEngine *engine, const char *rates_json);
void scalk_reset_fx_rates(ScalkEngine *engine);
char *scalk_export_markdown(ScalkEngine *eng, const char *buffer, const char *source_name);
char *scalk_export_session_json(ScalkEngine *eng, const char *buffer, const char *source_name);
char *scalk_export_csv(ScalkEngine *eng, const char *buffer);
char *scalk_catalog_json(const ScalkEngine *eng);
char *scalk_toggle_comment(const char *buffer, size_t sel_start, size_t sel_end);

void scalk_string_free(char *s);

#ifdef __cplusplus
}
#endif

#endif /* SCALK_CORE_H */
