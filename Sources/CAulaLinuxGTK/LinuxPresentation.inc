#include "F75Scene.h"
#include <webkit/webkit.h>
/* GTK presentation helpers. Included after transport callbacks so all GTK state
 * stays on the main thread; workers receive immutable command snapshots. */
extern void aula_preview_color(int, int, int, int, int, int, double, double, double, double *);
extern int aula_preview_key(int, double *, char *);
extern int aula_profiles(int, int, const char *, int *, char *, int);
extern void *aula_music_preview_create(int effect);
extern void aula_music_preview_advance(void *preview, uint32_t *colors, int count);
extern void aula_music_preview_destroy(void *preview);

typedef struct { double x, y, w, h, light, row; char label[32]; } PreviewKey;
static PreviewKey preview_keys[96];
static int preview_key_count;

typedef struct {
    AulaLinuxUI *ui;
    int kind; /* 0 home, 1 editing, 2 screen, 3 keymap, 4 per key, 5 music */
    void *music_preview;
    int music_effect;
    gint64 music_frame_time;
    uint32_t music_colors[96];
    GtkWidget *overlay;
    GdkPixbuf *last_frame;
    gboolean pending,resend,reset_image;
    FScene scene;
    cairo_surface_t *frame;
    double pitch, yaw, zoom, start_pitch, start_yaw;
    gboolean dirty, dragged;
} KeyboardStage;

typedef struct { AulaLinuxUI *ui; int mode; } EffectSample;

static LightingState current_lighting(AulaLinuxUI *ui) {
    return (LightingState){ selected_index(ui->rgb_mode, 11),
        gtk_spin_button_get_value_as_int(GTK_SPIN_BUTTON(ui->rgb_brightness)),
        gtk_spin_button_get_value_as_int(GTK_SPIN_BUTTON(ui->rgb_speed)),
        selected_index(ui->rgb_direction, 0), gtk_switch_get_active(GTK_SWITCH(ui->rgb_colorful)), selected_color(ui->rgb_color) };
}

static gboolean lighting_equal(LightingState a, LightingState b) {
    return a.mode == b.mode && a.brightness == b.brightness && a.speed == b.speed &&
        a.direction == b.direction && a.colorful == b.colorful && a.color == b.color;
}

static LightingState stage_lighting(KeyboardStage *stage) {
    if (stage->kind == 3) return (LightingState){1, 2, 2, 0, 0, 0xffffff};
    if (stage->kind == 1 || stage->kind == 5) return current_lighting(stage->ui);
    if (stage->ui->has_applied) return stage->ui->applied;
    return (LightingState){7, 2, 2, 0, 0, 0xffffff};
}

static void effect_color(LightingState s, double x, double y, double time, double *rgb) {
    aula_preview_color(s.mode, s.brightness, s.speed, s.direction, s.colorful, s.color, x, y, time, rgb);
}

static void rounded(cairo_t *cr, double x, double y, double w, double h, double r) {
    cairo_new_sub_path(cr);
    cairo_arc(cr, x+w-r, y+r, r, -G_PI/2, 0);
    cairo_arc(cr, x+w-r, y+h-r, r, 0, G_PI/2);
    cairo_arc(cr, x+r, y+h-r, r, G_PI/2, G_PI);
    cairo_arc(cr, x+r, y+r, r, G_PI, 3*G_PI/2);
    cairo_close_path(cr);
}

static void gradient_fill(cairo_t *cr, double y, double height, double top, double bottom) {
    cairo_pattern_t *pattern = cairo_pattern_create_linear(0, y, 0, y+height);
    cairo_pattern_add_color_stop_rgb(pattern, 0, top, top, top);
    cairo_pattern_add_color_stop_rgb(pattern, 1, bottom, bottom, bottom);
    cairo_set_source(cr, pattern);
    cairo_fill(cr);
    cairo_pattern_destroy(pattern);
}

/* Shared sculpted cap geometry for Home and the offline guide. */
static void paint_keycap(cairo_t *cr, double x, double y, double w, double h, double unit, gboolean light, double lift) {
    rounded(cr, x, y, w, h, unit*.13);
    gradient_fill(cr, y, h, light ? .66 : .13+lift, light ? .5 : .07+lift);
    rounded(cr, x+unit*.09, y+unit*.05, w-unit*.18, h-unit*.2, unit*.1);
    gradient_fill(cr, y+unit*.05, h-unit*.2, light ? .86 : .24+lift, light ? .74 : .17+lift);
}

static void stage_drag_start(GtkGestureDrag *gesture, double x, double y, gpointer data) {
    KeyboardStage *stage=data;
    stage->start_pitch=stage->pitch;
    stage->start_yaw=stage->yaw;
    stage->dragged=FALSE;
}

static void stage_drag(GtkGestureDrag *gesture, double dx, double dy, gpointer data) {
    KeyboardStage *stage=data;
    if(!stage->dragged && hypot(dx,dy)<5) return;
    stage->dragged=TRUE;
    gtk_gesture_set_state(GTK_GESTURE(gesture),GTK_EVENT_SEQUENCE_CLAIMED);
    stage->pitch=CLAMP(stage->start_pitch-dy*.006,0,.65);
    stage->yaw=CLAMP(stage->start_yaw+dx*.006,-.65,.65);
    stage->dirty=TRUE;
    gtk_widget_queue_draw(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture)));
}

static gboolean stage_scroll(GtkEventControllerScroll *controller, double dx, double dy, gpointer data) {
    if(!(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(controller)) & GDK_CONTROL_MASK)) return FALSE;
    KeyboardStage *stage=data;
    stage->zoom=CLAMP(stage->zoom*exp(-dy*.12),.75,2);
    stage->dirty=TRUE;
    gtk_widget_queue_draw(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(controller)));
    return TRUE;
}

typedef enum { SCENE_LOADING, SCENE_LOADED, SCENE_VISIBLE, SCENE_FAILED } SceneState;

typedef struct {
    SceneState state;
    guint timeout;
    gint64 fade_start;
} SceneRenderer;

static SceneRenderer *renderer_for(GtkWidget *web) {
    return g_object_get_data(G_OBJECT(web),"renderer");
}

static gboolean uses_cairo(KeyboardStage *stage) {
    GtkWidget *web=stage->ui->keyboard_web;
    return !web || renderer_for(web)->state==SCENE_FAILED;
}

static int stage_hit(GtkWidget *widget,double x,double y) {
    KeyboardStage *stage=g_object_get_data(G_OBJECT(widget),"scene");
    if(!stage || !uses_cairo(stage) || stage->dragged || stage->dirty) return -1;
    return f_pick(&stage->scene,x,y);
}

static gboolean stage_geometry(KeyboardStage *stage,int width,int height) {
    FScene *scene=&stage->scene;
    if(!stage->dirty && scene->surface && scene->width==width && scene->height==height) return TRUE;
    if(!f_begin(scene,width,height,stage->pitch,stage->yaw,stage->zoom)) return FALSE;
    if(stage->frame) cairo_surface_destroy(stage->frame);
    stage->frame=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,width,height);
    stage->dirty=cairo_surface_status(stage->frame)!=CAIRO_STATUS_SUCCESS;
    return !stage->dirty;
}

// WebKitGTK loads only files installed with the application. A separate
// drawing area remains available when WebGL 2 cannot create a context.
static void toggle_scene_key(AulaLinuxUI *ui,int i);

static void stage_redraw(GtkWidget *overlay) {
    gtk_widget_queue_draw(gtk_overlay_get_child(GTK_OVERLAY(overlay)));
}

static void free_renderer(gpointer data) {
    SceneRenderer *renderer=data;
    g_clear_handle_id(&renderer->timeout,g_source_remove);
    g_free(renderer);
}

static void scene_failed(GtkWidget *web) {
    SceneRenderer *renderer=renderer_for(web);
    if(renderer->state==SCENE_FAILED) return;
    renderer->state=SCENE_FAILED;
    g_clear_handle_id(&renderer->timeout,g_source_remove);
    gtk_widget_set_visible(web,FALSE);
    GtkWidget *overlay=gtk_widget_get_parent(web);
    if(overlay) stage_redraw(overlay);
}

static gboolean scene_timeout(gpointer data) {
    SceneRenderer *renderer=renderer_for(data);
    // WebKit pauses animation frames when the user leaves the preview.
    if(renderer->state==SCENE_LOADED && !gtk_widget_get_mapped(data)) return G_SOURCE_CONTINUE;
    renderer->timeout=0;
    scene_failed(data);
    return G_SOURCE_REMOVE;
}

static gboolean fade_scene(GtkWidget *web,GdkFrameClock *clock,gpointer data) {
    SceneRenderer *renderer=renderer_for(web);
    if(renderer->state!=SCENE_VISIBLE) return G_SOURCE_REMOVE;
    double t=(gdk_frame_clock_get_frame_time(clock)-renderer->fade_start)/200000.0;
    gtk_widget_set_opacity(web,CLAMP(t,0,1));
    return t<1;
}

static void scene_message(WebKitUserContentManager *manager,JSCValue *value,GtkWidget *web) {
    SceneRenderer *renderer=renderer_for(web);
    if(renderer->state==SCENE_FAILED || !jsc_value_is_string(value)) return;
    GtkWidget *overlay=gtk_widget_get_parent(web);
    g_autofree char *message=jsc_value_to_string(value);
    if(!strcmp(message,"failed")) { scene_failed(web); return; }
    if(!strcmp(message,"loaded") && renderer->state==SCENE_LOADING) {
        renderer->state=SCENE_LOADED;
        if(overlay) stage_redraw(overlay);
        return;
    }
    if(!strcmp(message,"ready") && renderer->state==SCENE_LOADED) {
        renderer->state=SCENE_VISIBLE;
        g_clear_handle_id(&renderer->timeout,g_source_remove);
        gboolean animate=TRUE;
        g_object_get(gtk_widget_get_settings(web),"gtk-enable-animations",&animate,NULL);
        gtk_widget_set_can_target(web,TRUE);
        if(animate) {
            renderer->fade_start=g_get_monotonic_time();
            gtk_widget_add_tick_callback(web,fade_scene,NULL,NULL);
        } else gtk_widget_set_opacity(web,1);
        return;
    }
    if(!overlay || renderer->state!=SCENE_VISIBLE) return;
    KeyboardStage *stage=g_object_get_data(G_OBJECT(overlay),"scene");
    char *end=NULL;
    long index=strtol(message,&end,10);
    if(!stage || stage->ui->closed || stage->ui->busy ||
       !gtk_widget_is_sensitive(overlay) || end==message || *end || index<0 || index>=preview_key_count) return;
    if(stage->kind==4) toggle_scene_key(stage->ui,(int)index);
    if(stage->kind==3) gtk_combo_box_set_active_id(GTK_COMBO_BOX(stage->ui->keymap_key),message);
}

static GtkWidget *preload_scene(GtkWidget *window) {
    g_autofree char *exe=g_file_read_link("/proc/self/exe",NULL);
    if(!exe) return NULL;
    g_autofree char *dir=g_path_get_dirname(exe);
    g_autofree char *file=g_build_filename(dir,"F75","index.html",NULL);
    if(!g_file_test(file,G_FILE_TEST_IS_REGULAR)) {
        if(!g_path_is_absolute(__FILE__)) return NULL;
        g_autofree char *source=g_path_get_dirname(__FILE__);
        g_free(file);
        file=g_build_filename(source,"..","AulaF75MaxDriver","Resources","F75","index.html",NULL);
        if(!g_file_test(file,G_FILE_TEST_IS_REGULAR)) return NULL;
    }
    g_autofree char *uri=g_filename_to_uri(file,NULL,NULL);
    if(!uri) return NULL;
    GtkWidget *widget=webkit_web_view_new();
    // Keep the same WebGL context alive while moving between GTK overlays.
    g_object_set_data_full(G_OBJECT(window),"keyboard-web",g_object_ref_sink(widget),g_object_unref);
    SceneRenderer *renderer=g_new0(SceneRenderer,1);
    g_object_set_data_full(G_OBJECT(widget),"renderer",renderer,free_renderer);
    renderer->timeout=g_timeout_add_seconds(30,scene_timeout,widget);
    WebKitWebView *web=WEBKIT_WEB_VIEW(widget);
    const GdkRGBA transparent={0,0,0,0};
    webkit_web_view_set_background_color(web,&transparent);
    WebKitSettings *settings=webkit_web_view_get_settings(web);
    webkit_settings_set_enable_webgl(settings,TRUE);
    webkit_settings_set_allow_file_access_from_file_urls(settings,TRUE);
    WebKitUserContentManager *manager=webkit_web_view_get_user_content_manager(web);
    g_signal_connect_object(manager,"script-message-received::aula",G_CALLBACK(scene_message),widget,0);
    webkit_user_content_manager_register_script_message_handler(manager,"aula",NULL);
    gtk_widget_set_can_target(widget,FALSE);
    // GTK skips snapshots at zero opacity, stalling WebKit’s first animation frame.
    gtk_widget_set_opacity(widget,1.0/255);
    g_signal_connect_swapped(web,"web-process-terminated",G_CALLBACK(scene_failed),widget);
    webkit_web_view_load_uri(web,uri);
    return widget;
}

static void mount_scene(GtkWidget *overlay,gpointer data) {
    KeyboardStage *stage=data;
    if(uses_cairo(stage)) return;
    GtkWidget *web=stage->ui->keyboard_web;
    GtkWidget *previous=gtk_widget_get_parent(web);
    if(previous!=overlay) {
        if(previous) gtk_overlay_remove_overlay(GTK_OVERLAY(previous),web);
        gtk_overlay_add_overlay(GTK_OVERLAY(overlay),web);
        stage->reset_image=TRUE;
    }
    stage_redraw(overlay);
}

static void scene_updated(GObject *web,GAsyncResult *result,gpointer data) {
    GObject *area=data;
    KeyboardStage *s=g_object_get_data(area,"scene");
    GError *error=NULL;
    JSCValue *value=webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(web),result,&error);
    g_clear_object(&value);
    s->pending=FALSE;
    if(error) {
        scene_failed(GTK_WIDGET(web));
        g_error_free(error);
    }
    if(s->resend) gtk_widget_queue_draw(GTK_WIDGET(area));
    g_object_unref(area);
}

static void update_scene(GtkDrawingArea *area,KeyboardStage *stage,const uint32_t *palette) {
    if(stage->pending) { stage->resend=TRUE; return; }
    stage->resend=FALSE;
    GString *js=g_string_new("apply([");
    for(int i=0;i<preview_key_count;i++) g_string_append_printf(js,"%s%u",i?",":"",palette[i]&0xffffff);
    g_string_append(js,"],[");
    gboolean first=TRUE;
    for(int i=0;i<preview_key_count;i++) if(palette[i]&0x1000000) {
        g_string_append_printf(js,"%s%d",first?"":",",i);
        first=FALSE;
    }
    g_string_append(js,"],");
    GdkPixbuf *frame=NULL;
    if(stage->kind==2 && stage->ui->display_frames && stage->ui->display_frames->len)
        frame=g_ptr_array_index(stage->ui->display_frames,stage->ui->current_frame);
    if(!stage->reset_image && frame==stage->last_frame) g_string_append(js,"null");
    else {
        stage->reset_image=FALSE;
        g_set_object(&stage->last_frame,frame);
        g_autofree char *bytes=NULL;
        gsize size=0;
        if(frame && gdk_pixbuf_save_to_buffer(frame,&bytes,&size,"png",NULL,NULL)) {
            g_autofree char *encoded=g_base64_encode((guchar *)bytes,size);
            g_string_append_printf(js,"'%s'",encoded);
        } else g_string_append(js,"''");
    }
    g_string_append_printf(js,",{section:%d})",stage->kind);
    stage->pending=TRUE;
    webkit_web_view_evaluate_javascript(WEBKIT_WEB_VIEW(stage->ui->keyboard_web),js->str,-1,NULL,NULL,NULL,
                                        scene_updated,g_object_ref(area));
    g_string_free(js,TRUE);
}

static void draw_keyboard(GtkDrawingArea *area, cairo_t *cr, int width, int height, gpointer data) {
    (void)area;
    KeyboardStage *stage=data;
    if (!stage->ui->rgb_mode) return;
    LightingState settings=stage_lighting(stage);
    gboolean animations=TRUE;
    g_object_get(gtk_settings_get_default(),"gtk-enable-animations",&animations,NULL);
    double time=animations ? (g_get_monotonic_time()-stage->ui->animation_start)/1e6 : 1.7;
    if (stage->kind == 5) {
        int effect = selected_index(stage->ui->music_effect, 0);
        gint64 now = g_get_monotonic_time();
        gboolean reset = !stage->music_preview || stage->music_effect != effect;
        if (reset) {
            if (stage->music_preview) aula_music_preview_destroy(stage->music_preview);
            stage->music_preview = aula_music_preview_create(effect);
            stage->music_effect = effect;
        }
        if (reset || (animations && now - stage->music_frame_time >= 48000)) {
            aula_music_preview_advance(stage->music_preview, stage->music_colors, preview_key_count);
            stage->music_frame_time = now;
        }
    }
    if(preview_key_count!=G_N_ELEMENTS(f_ids)) return;
    FScene *scene=&stage->scene;
    uint32_t palette[96]={0};
    const char *key_id=stage->kind==3 ? gtk_combo_box_get_active_id(GTK_COMBO_BOX(stage->ui->keymap_key)) : NULL;
    int selected_key=key_id ? atoi(key_id) : -1;
    double colors[96][3];
    for(int i=0;i<preview_key_count;i++) {
        PreviewKey k=preview_keys[i];
        if (stage->kind == 4 || stage->kind == 5) {
            uint32_t color = stage->kind == 4 ? stage->ui->key_colors[i] : stage->music_colors[i];
            double scale = stage->kind == 4 ? 1. / 255 : settings.brightness / (5. * 255);
            colors[i][0] = ((color >> 16) & 255) * scale;
            colors[i][1] = ((color >> 8) & 255) * scale;
            colors[i][2] = (color & 255) * scale;
        } else {
            effect_color(settings,(k.x+k.w/2)/16.,(k.y+k.h/2)/6.4,time,colors[i]);
        }
        gboolean selected=selected_key==i || (stage->kind==4 && stage->ui->key_selected[i]);
        palette[i]=selected ? 0x1000000 : 0;
        for(int j=0;j<3;j++) palette[i]|=(uint32_t)CLAMP(colors[i][j]*255,0,255)<<(16-j*8);
    }
    if(!uses_cairo(stage)) {
        GtkWidget *web=stage->ui->keyboard_web;
        if(gtk_widget_get_parent(web)==stage->overlay && renderer_for(web)->state!=SCENE_LOADING)
            update_scene(area,stage,palette);
        return;
    }
    if(!stage_geometry(stage,width,height)) return;
    cairo_surface_flush(stage->frame);
    uint32_t *pixels=(uint32_t *)cairo_image_surface_get_data(stage->frame);
    for(int i=0;i<width*height;i++) pixels[i]=f_color(scene->surface[i],palette);
    cairo_surface_mark_dirty(stage->frame);
    cairo_set_source_surface(cr,stage->frame,0,0);
    cairo_paint(cr);
    double u=scene->unit;
    cairo_save(cr);
    FPoint panel=scene->anchors[96];
    cairo_translate(cr,panel.x,panel.y);
    cairo_matrix_t transform;
    cairo_matrix_init(&transform,u*cos(scene->yaw),0,u*sin(scene->pitch)*sin(scene->yaw),u*cos(scene->pitch),0,0);
    cairo_transform(cr,&transform);
    cairo_translate(cr,-15.05,-1);
    if(stage->kind==2 && stage->ui->display_frames && stage->ui->display_frames->len) {
        GdkPixbuf *frame=g_ptr_array_index(stage->ui->display_frames,stage->ui->current_frame);
        cairo_save(cr);
        rounded(cr,14.56,.61,.98,.78,.04); cairo_clip(cr);
        cairo_translate(cr,14.56,.61); cairo_scale(cr,.98/128,.78/128);
        gdk_cairo_set_source_pixbuf(cr,frame,0,0);
        cairo_pattern_set_filter(cairo_get_source(cr),CAIRO_FILTER_NEAREST); cairo_paint(cr); cairo_restore(cr);
    } else {
        rounded(cr,14.56,.61,.98,.78,.04);
        cairo_set_source_rgb(cr,.04,.06,.12); cairo_fill(cr);
        GDateTime *now=g_date_time_new_now_local(); char *clock=g_date_time_format(now,"%H:%M");
        cairo_set_source_rgba(cr,1,1,1,.9); cairo_set_font_size(cr,.24);
        cairo_move_to(cr,14.7,1.09); cairo_show_text(cr,clock);
        g_free(clock); g_date_time_unref(now);
    }
    cairo_restore(cr);
}

static void free_stage(gpointer data) {
    KeyboardStage *s=data;
    if(s->music_preview) aula_music_preview_destroy(s->music_preview);
    g_clear_object(&s->last_frame);
    free(s->scene.surface);
    if(s->frame) cairo_surface_destroy(s->frame);
    g_free(s);
}

static GtkWidget *keyboard_stage(AulaLinuxUI *ui, int kind, int height) {
    if(!preview_key_count) {
        double geometry[6]; char label[32]={0};
        while(preview_key_count<96 && aula_preview_key(preview_key_count,geometry,label)) {
            PreviewKey *k=&preview_keys[preview_key_count++];
            k->x=geometry[0]; k->y=geometry[1]; k->w=geometry[2]; k->h=geometry[3];
            k->light=geometry[4]; k->row=geometry[5]; g_strlcpy(k->label,label,sizeof(k->label));
        }
    }
    GtkWidget *area=gtk_drawing_area_new();
    gtk_drawing_area_set_content_height(GTK_DRAWING_AREA(area),height);
    KeyboardStage *stage=g_new0(KeyboardStage,1); stage->ui=ui; stage->kind=kind;
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area),draw_keyboard,stage,free_stage);
    stage->pitch=.38;
    stage->zoom=1;
    g_object_set_data(G_OBJECT(area),"scene",stage);
    GtkGesture *drag=gtk_gesture_drag_new();
    g_signal_connect(drag,"drag-begin",G_CALLBACK(stage_drag_start),stage);
    g_signal_connect(drag,"drag-update",G_CALLBACK(stage_drag),stage);
    gtk_widget_add_controller(area,GTK_EVENT_CONTROLLER(drag));
    GtkEventController *scroll=gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_VERTICAL);
    g_signal_connect(scroll,"scroll",G_CALLBACK(stage_scroll),stage);
    gtk_widget_add_controller(area,scroll);
    add_class(area,"keyboard-stage");
    gtk_widget_set_tooltip_text(area,"Ctrl + ↕  ·  F75 by keshavV20 (adapted) · CC BY 4.0");
    GtkWidget *overlay=gtk_overlay_new();
    stage->overlay=overlay;
    gtk_overlay_set_child(GTK_OVERLAY(overlay),area);
    g_object_set_data(G_OBJECT(overlay),"scene",stage);
    g_signal_connect(overlay,"map",G_CALLBACK(mount_scene),stage);
    return overlay;
}

static void draw_swatch(GtkDrawingArea *area, cairo_t *cr, int width, int height, gpointer data) {
    (void)area;
    EffectSample *sample=data;
    LightingState settings=current_lighting(sample->ui); settings.mode=sample->mode; settings.brightness=5;
    rounded(cr,0,0,width,height,8); cairo_clip(cr);
    cairo_set_source_rgb(cr,.06,.06,.06); cairo_paint(cr);
    for(int x=0;x<12;x++) {
        double rgb[3]={0};
        for(int y=0;y<3;y++) {
            double c[3]; effect_color(settings,(x+.5)/12.,.25+y*.25,1.7,c);
            for(int i=0;i<3;i++) rgb[i]=fmax(rgb[i],c[i]);
        }
        cairo_set_source_rgb(cr,rgb[0],rgb[1],rgb[2]);
        cairo_rectangle(cr,x*width/12.,0,width/12.+.5,height); cairo_fill(cr);
    }
}

static void effect_selected(GtkButton *button, gpointer data) {
    AulaLinuxUI *ui=data;
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->rgb_mode),GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button),"mode")));
}

static void update_lighting_preview(AulaLinuxUI *ui) {
    if(!ui->rgb_mode || ui->loading_controls) return;
    LightingState current=current_lighting(ui);
    gboolean dirty=ui->per_key_brightness || !ui->has_applied || !lighting_equal(current,ui->applied);
    gtk_label_set_text(GTK_LABEL(ui->apply_hint), L(dirty ? "Preview · not applied" : "Last sent"));
    g_autofree char *caption = g_strdup_printf("%s · %s", L("Effects"), L(rgb_modes[current.mode]));
    gtk_label_set_text(GTK_LABEL(ui->gallery), caption);
    gtk_widget_set_visible(ui->preview_badge,dirty);
    gtk_widget_set_sensitive(ui->revert_button,ui->has_applied && dirty && !ui->busy);
    gtk_widget_set_sensitive(ui->rgb_color,!current.colorful && !ui->busy);
    for(GtkWidget *child=gtk_widget_get_first_child(ui->effect_flow);child;child=gtk_widget_get_next_sibling(child)) {
        GtkWidget *button=gtk_flow_box_child_get_child(GTK_FLOW_BOX_CHILD(child));
        int mode=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button),"mode"));
        if(mode==current.mode) add_class(button,"selected-effect");
        else gtk_widget_remove_css_class(button,"selected-effect");
        gtk_widget_queue_draw(button);
    }
    stage_redraw(ui->lighting_stage);
    if(ui->profile_update) gtk_widget_set_sensitive(ui->profile_update,ui->selected_profile>=0 && !ui->busy);
}

static void lighting_changed(GtkWidget *widget, gpointer data) { (void)widget; update_lighting_preview(data); }
static void colorful_changed(GObject *object, GParamSpec *pspec, gpointer data) { (void)object; (void)pspec; update_lighting_preview(data); }

static void load_lighting(AulaLinuxUI *ui, LightingState s) {
    ui->loading_controls=TRUE;
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->rgb_mode),s.mode);
    gtk_spin_button_set_value(GTK_SPIN_BUTTON(ui->rgb_brightness),s.brightness);
    gtk_spin_button_set_value(GTK_SPIN_BUTTON(ui->rgb_speed),s.speed);
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->rgb_direction),s.direction);
    gtk_switch_set_active(GTK_SWITCH(ui->rgb_colorful),s.colorful);
    GdkRGBA c={((s.color>>16)&255)/255.,((s.color>>8)&255)/255.,(s.color&255)/255.,1};
    gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(ui->rgb_color),&c);
    ui->loading_controls=FALSE; update_lighting_preview(ui);
}

static void revert_lighting(GtkButton *button, gpointer data) {
    (void)button; AulaLinuxUI *ui=data; if(ui->has_applied) load_lighting(ui,ui->applied);
}

typedef struct { AulaLinuxUI *ui; int kind, index; GtkWidget *entry; } ProfileAction;

static void state_values(LightingState s, int *v) {
    v[0]=s.mode; v[1]=s.brightness; v[2]=s.speed; v[3]=s.direction; v[4]=s.colorful; v[5]=s.color;
}
static LightingState values_state(int *v) { return (LightingState){v[0],v[1],v[2],v[3],v[4],v[5]}; }
static void refresh_profiles(AulaLinuxUI *ui);

static void select_profile(AulaLinuxUI *ui, int index) {
    int v[6]={0}; char name[512]={0};
    if(aula_profiles(0,index,NULL,v,name,sizeof(name))<0) { append_log(ui,name); return; }
    ui->selected_profile=index; ui->selected_profile_settings=values_state(v); ui->has_profile_settings=TRUE;
    load_lighting(ui,ui->selected_profile_settings); refresh_profiles(ui);
}

static void profile_confirmation_done(GObject *object, GAsyncResult *result, gpointer data) {
    ProfileAction *a=data; GError *error=NULL;
    int answer=gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(object),result,&error);
    if(answer==1 && !a->ui->closed && !a->ui->busy) {
        if(a->kind==4) {
            int v[6]={0}; char message[512]={0};
            if(aula_profiles(4,a->index,NULL,v,message,sizeof(message))<0) append_log(a->ui,message);
            else { a->ui->selected_profile=-1; a->ui->has_profile_settings=FALSE; refresh_profiles(a->ui); }
        } else select_profile(a->ui,a->index);
    }
    g_clear_error(&error); g_object_unref(a->ui->window); g_free(a);
}

static void confirm_profile(AulaLinuxUI *ui, int kind, int index) {
    ProfileAction *a=g_new0(ProfileAction,1); a->ui=ui; a->kind=kind; a->index=index;
    GtkAlertDialog *dialog=gtk_alert_dialog_new("%s",L(kind==4 ? "Delete this profile?" : "Discard your unsaved lighting changes?"));
    const char *buttons[]={L("Cancel"),L(kind==4 ? "Delete" : "Discard and Switch"),NULL};
    gtk_alert_dialog_set_buttons(dialog,buttons); gtk_alert_dialog_set_cancel_button(dialog,0);
    gtk_alert_dialog_set_default_button(dialog,0); g_object_ref(ui->window);
    gtk_alert_dialog_choose(dialog,ui->window,NULL,profile_confirmation_done,a); g_object_unref(dialog);
}

static void profile_clicked(GtkButton *button, gpointer data) {
    AulaLinuxUI *ui=data; if(ui->busy) return;
    int index=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button),"profile-index"));
    if (g_object_get_data(G_OBJECT(button), "quick")) {
        apply_quick_profile(ui, index);
        return;
    }
    LightingState current=current_lighting(ui);
    gboolean saved=ui->has_profile_settings && lighting_equal(current,ui->selected_profile_settings);
    gboolean applied=ui->has_applied && lighting_equal(current,ui->applied);
    gboolean untouched=!ui->has_profile_settings && !ui->has_applied && lighting_equal(current,ui->launch);
    if(!saved && !applied && !untouched) confirm_profile(ui,0,index);
    else select_profile(ui,index);
}

static void draw_profile_swatch(GtkDrawingArea *area, cairo_t *cr, int width, int height, gpointer data) {
    (void)area; LightingState *s=data;
    for(int x=0;x<12;x++) {
        double c[3]={0};
        for(int y=0;y<3;y++) {
            double rgb[3]; effect_color(*s,(x+.5)/12.,.25+y*.25,1.7,rgb);
            for(int j=0;j<3;j++) c[j]=fmax(c[j],rgb[j]);
        }
        cairo_set_source_rgb(cr,c[0],c[1],c[2]);
        cairo_rectangle(cr,x*width/12.,0,width/12.+1,height); cairo_fill(cr);
    }
}

static void refresh_profiles(AulaLinuxUI *ui) {
    GtkWidget *flows[]={ui->profiles_flow,ui->home_profiles};
    int values[6]={0}; char name[512]={0};
    int count=aula_profiles(0,-1,NULL,values,name,sizeof(name));
    if(count<0) { append_log(ui,name); count=0; }
    ui->profile_count=count;
    gtk_widget_set_visible(ui->home_profiles_panel, count > 0 && can_configure_keyboard(ui));
    g_clear_pointer(&ui->profile_names, g_ptr_array_unref);
    ui->profile_names=g_ptr_array_new_with_free_func(g_free);
    for(int f=0;f<2;f++) {
        GtkWidget *flow=flows[f];
        while(gtk_widget_get_first_child(flow)) gtk_flow_box_remove(GTK_FLOW_BOX(flow),gtk_widget_get_first_child(flow));
        for(int i=0;i<count;i++) {
            if(aula_profiles(0,i,NULL,values,name,sizeof(name))<0) break;
            if(f==0) g_ptr_array_add(ui->profile_names,g_strdup(name));
            GtkWidget *button=gtk_button_new(); GtkWidget *box=hbox_new(8);
            LightingState *state=g_new(LightingState,1); *state=values_state(values);
            GtkWidget *swatch=gtk_drawing_area_new(); gtk_widget_set_size_request(swatch,34,22);
            gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(swatch),draw_profile_swatch,state,g_free);
            GtkWidget *title=label_new(name,NULL); gtk_label_set_wrap(GTK_LABEL(title),FALSE);
            gtk_label_set_ellipsize(GTK_LABEL(title),PANGO_ELLIPSIZE_END);
            gtk_box_append(GTK_BOX(box),swatch); gtk_box_append(GTK_BOX(box),title);
            gtk_button_set_child(GTK_BUTTON(button),box);
            g_object_set_data(G_OBJECT(button),"profile-index",GINT_TO_POINTER(i));
            g_signal_connect(button,"clicked",G_CALLBACK(profile_clicked),ui);
            g_object_set_data(G_OBJECT(button), "quick", GINT_TO_POINTER(f));
            if (f ? (ui->has_applied && !ui->per_key_brightness && lighting_equal(*state, ui->applied))
                  : i == ui->selected_profile) add_class(button, "selected-effect");
            gtk_widget_set_sensitive(button,!ui->busy);
            gtk_flow_box_insert(GTK_FLOW_BOX(flow),button,-1);
        }
        if(count==0) gtk_flow_box_insert(GTK_FLOW_BOX(flow),label_new("No saved profiles yet. Set up a look you like and save it.","muted"),-1);
    }
    gtk_widget_set_sensitive(ui->profile_update,ui->selected_profile>=0 && !ui->busy);
    gtk_widget_set_sensitive(ui->profile_rename,ui->selected_profile>=0 && !ui->busy);
    gtk_widget_set_sensitive(ui->profile_delete,ui->selected_profile>=0 && !ui->busy);
    tray_refresh(ui);
}

static void profile_name_response(GtkDialog *dialog, int response, gpointer data) {
    ProfileAction *a=data;
    if(response==GTK_RESPONSE_ACCEPT && !a->ui->closed && !a->ui->busy) {
        int v[6]; state_values(current_lighting(a->ui),v); char result[512]={0};
        const char *name=gtk_editable_get_text(GTK_EDITABLE(a->entry));
        int count=aula_profiles(a->kind,a->index,name,v,result,sizeof(result));
        if(count<0) append_log(a->ui,result);
        else {
            if(a->kind==1) { a->ui->selected_profile=count-1; a->ui->selected_profile_settings=current_lighting(a->ui); a->ui->has_profile_settings=TRUE; }
            refresh_profiles(a->ui);
        }
    }
    gtk_window_destroy(GTK_WINDOW(dialog)); g_object_unref(a->ui->window); g_free(a);
}
static void profile_name_changed(GtkEditable *entry, gpointer data) {
    char *name=g_strdup(gtk_editable_get_text(entry)); g_strstrip(name);
    gtk_dialog_set_response_sensitive(GTK_DIALOG(data),GTK_RESPONSE_ACCEPT,name[0]!=0); g_free(name);
}
static void profile_name_dialog(GtkButton *button, gpointer data) {
    AulaLinuxUI *ui=data; if(ui->busy) return;
    int kind=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button),"profile-action"));
    ProfileAction *a=g_new0(ProfileAction,1); a->ui=ui; a->kind=kind; a->index=ui->selected_profile;
    GtkWidget *dialog=gtk_dialog_new_with_buttons(L(kind==1 ? "Save as New Profile" : "Rename Profile"),ui->window,GTK_DIALOG_MODAL,
        L("Cancel"),GTK_RESPONSE_CANCEL,L("Save"),GTK_RESPONSE_ACCEPT,NULL);
    a->entry=gtk_entry_new(); gtk_widget_set_margin_start(a->entry,20); gtk_widget_set_margin_end(a->entry,20);
    gtk_widget_set_margin_top(a->entry,16); gtk_widget_set_margin_bottom(a->entry,16);
    gtk_widget_set_size_request(a->entry,300,-1); gtk_entry_set_max_length(GTK_ENTRY(a->entry),100);
    gtk_entry_set_activates_default(GTK_ENTRY(a->entry),TRUE);
    gtk_dialog_set_default_response(GTK_DIALOG(dialog),GTK_RESPONSE_ACCEPT);
    if(kind==3) { int v[6]={0}; char name[512]={0}; aula_profiles(0,ui->selected_profile,NULL,v,name,sizeof(name)); gtk_editable_set_text(GTK_EDITABLE(a->entry),name); }
    gtk_box_append(GTK_BOX(gtk_dialog_get_content_area(GTK_DIALOG(dialog))),a->entry);
    g_signal_connect(a->entry,"changed",G_CALLBACK(profile_name_changed),dialog);
    profile_name_changed(GTK_EDITABLE(a->entry),dialog);
    g_object_ref(ui->window); g_signal_connect(dialog,"response",G_CALLBACK(profile_name_response),a);
    gtk_window_present(GTK_WINDOW(dialog));
}
static void profile_update_clicked(GtkButton *button, gpointer data) {
    (void)button; AulaLinuxUI *ui=data; if(ui->busy || ui->selected_profile<0) return;
    int v[6]; state_values(current_lighting(ui),v); char message[512]={0};
    if(aula_profiles(2,ui->selected_profile,NULL,v,message,sizeof(message))<0) append_log(ui,message);
    else { ui->selected_profile_settings=current_lighting(ui); ui->has_profile_settings=TRUE; refresh_profiles(ui); }
}
static void profile_delete_clicked(GtkButton *button, gpointer data) {
    (void)button; AulaLinuxUI *ui=data; if(!ui->busy && ui->selected_profile>=0) confirm_profile(ui,4,ui->selected_profile);
}

typedef struct { char *path; int fit; PhotoCrop crop; guint generation; GBytes *bytes; GPtrArray *frames; char error[512]; } ScreenJob;
static void screen_job_free(gpointer data) {
    ScreenJob *job=data; g_free(job->path); g_clear_pointer(&job->bytes,g_bytes_unref);
    g_clear_pointer(&job->frames,g_ptr_array_unref); g_free(job);
}
static GdkPixbuf *decode_frame(const unsigned char *stream, int index) {
    GdkPixbuf *image=gdk_pixbuf_new(GDK_COLORSPACE_RGB,FALSE,8,128,128);
    unsigned char *pixels=gdk_pixbuf_get_pixels(image); int stride=gdk_pixbuf_get_rowstride(image);
    const unsigned char *source=stream+256+index*128*128*2;
    for(int y=0;y<128;y++) for(int x=0;x<128;x++) {
        int i=(y*128+x)*2; unsigned int v=source[i]|(source[i+1]<<8);
        unsigned char *p=pixels+y*stride+x*3;
        unsigned int r=(v>>11)&31,g=(v>>5)&63,b=v&31;
        p[0]=(r<<3)|(r>>2); p[1]=(g<<2)|(g>>4); p[2]=(b<<3)|(b>>2);
    }
    return image;
}
static void screen_worker(GTask *task, gpointer source, gpointer data, GCancellable *cancel) {
    (void)source; (void)cancel; ScreenJob *job=data;
    unsigned char *stream=NULL; int length=0;
    if(encode_display_image(job->path,job->fit,job->crop,&stream,&length,job->error,sizeof(job->error))) {
        job->bytes=g_bytes_new_take(stream,length);
        job->frames=g_ptr_array_new_with_free_func(g_object_unref);
        for(int i=0;i<stream[0];i++) g_ptr_array_add(job->frames,decode_frame(stream,i));
    }
    g_task_return_boolean(task,job->bytes!=NULL);
}
static void set_screen_frame(AulaLinuxUI *ui, int index) {
    if(!ui->display_frames || !ui->display_frames->len) return;
    ui->current_frame=index;
    GdkTexture *texture=gdk_texture_new_for_pixbuf(g_ptr_array_index(ui->display_frames,index));
    gtk_picture_set_paintable(GTK_PICTURE(ui->screen_preview),GDK_PAINTABLE(texture)); g_object_unref(texture);
    char text[96]; snprintf(text,sizeof(text),"%d / %u",index+1,ui->display_frames->len);
    gtk_label_set_text(GTK_LABEL(ui->frame_label),ui->display_frames->len>1 ? text : L("Still image"));
    int i=0;
    for(GtkWidget *child=gtk_widget_get_first_child(ui->frame_strip);child;child=gtk_widget_get_next_sibling(child),i++) {
        GtkWidget *button=gtk_flow_box_child_get_child(GTK_FLOW_BOX_CHILD(child));
        if(i==index) add_class(button,"selected-effect"); else gtk_widget_remove_css_class(button,"selected-effect");
    }
    stage_redraw(ui->screen_stage);
}
static void thumbnail_clicked(GtkButton *button, gpointer data) {
    AulaLinuxUI *ui=data;
    int index=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button),"frame-index"));
    if(!ui->display_frames || (guint)index>=ui->display_frames->len) return;
    const unsigned char *bytes=g_bytes_get_data(ui->display_bytes,NULL);
    double elapsed=0; for(int i=0;i<index;i++) elapsed+=bytes[i+1]/500.;
    ui->animation_start=g_get_monotonic_time()-(gint64)(elapsed*1e6); set_screen_frame(ui,index);
}
static void screen_ready(GObject *object, GAsyncResult *result, gpointer data) {
    (void)object; AulaLinuxUI *ui=data;
    ScreenJob *job=g_task_get_task_data(G_TASK(result));
    if(ui->closed || job->generation!=ui->preview_generation) return;
    gboolean success=g_task_propagate_boolean(G_TASK(result),NULL);
    if(!success) { gtk_label_set_text(GTK_LABEL(ui->frame_label),L("Failed to encode image.")); append_log(ui,job->error); return; }
    g_clear_pointer(&ui->display_bytes,g_bytes_unref); g_clear_pointer(&ui->display_frames,g_ptr_array_unref);
    ui->display_bytes=g_bytes_ref(job->bytes); ui->display_frames=g_ptr_array_ref(job->frames);
    while(gtk_widget_get_first_child(ui->frame_strip)) gtk_flow_box_remove(GTK_FLOW_BOX(ui->frame_strip),gtk_widget_get_first_child(ui->frame_strip));
    // The strip is scrollable, so all encoded frames remain available.
    for(guint i=0;i<ui->display_frames->len;i++) {
        GtkWidget *button=gtk_button_new(); GtkWidget *picture=gtk_picture_new();
        GdkTexture *texture=gdk_texture_new_for_pixbuf(g_ptr_array_index(ui->display_frames,i));
        gtk_picture_set_paintable(GTK_PICTURE(picture),GDK_PAINTABLE(texture)); g_object_unref(texture);
        gtk_widget_set_size_request(picture,36,36); gtk_picture_set_can_shrink(GTK_PICTURE(picture),TRUE);
        gtk_button_set_child(GTK_BUTTON(button),picture);
        g_object_set_data(G_OBJECT(button),"frame-index",GINT_TO_POINTER(i));
        g_signal_connect(button,"clicked",G_CALLBACK(thumbnail_clicked),ui);
        gtk_flow_box_insert(GTK_FLOW_BOX(ui->frame_strip),button,-1);
    }
    gtk_widget_set_visible(ui->frame_strip,ui->display_frames->len>1);
    gtk_widget_set_visible(g_object_get_data(G_OBJECT(ui->frame_strip),"scroller"),ui->display_frames->len>1);
    ui->animation_start=g_get_monotonic_time(); set_screen_frame(ui,0); update_status_widgets(ui);
}
static void prepare_screen(AulaLinuxUI *ui) {
    if(!ui->selected_image_path) return;
    g_clear_pointer(&ui->display_bytes,g_bytes_unref); g_clear_pointer(&ui->display_frames,g_ptr_array_unref);
    gtk_picture_set_paintable(GTK_PICTURE(ui->screen_preview),NULL);
    gtk_label_set_text(GTK_LABEL(ui->frame_label),L("Preparing preview…"));
    gtk_widget_set_visible(ui->frame_strip,FALSE);
    gtk_widget_set_visible(g_object_get_data(G_OBJECT(ui->frame_strip),"scroller"),FALSE); ui->current_frame=0;
    stage_redraw(ui->screen_stage); gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(ui->upload_progress),0);
    ScreenJob *job=g_new0(ScreenJob,1); job->path=g_strdup(ui->selected_image_path);
    job->fit=selected_index(ui->fit_mode,0); job->crop=ui->photo_crop; job->generation=++ui->preview_generation;
    GTask *task=g_task_new(ui->window,NULL,screen_ready,ui);
    g_task_set_task_data(task,job,screen_job_free); g_task_run_in_thread(task,screen_worker); g_object_unref(task);
    update_status_widgets(ui);
}
static void fit_changed(GtkComboBox *combo, gpointer data) { (void)combo; prepare_screen(data); }
static gboolean image_dropped(GtkDropTarget *target, const GValue *value, double x, double y, gpointer data) {
    (void)target; (void)x; (void)y; AulaLinuxUI *ui=data; if(ui->busy) return FALSE;
    GFile *file=g_value_get_object(value); char *path=g_file_get_path(file); if(!path) return FALSE;
    g_free(ui->selected_image_path); ui->selected_image_path=path; ui->photo_crop=(PhotoCrop){0};
    char *name=g_path_get_basename(path); gtk_label_set_text(GTK_LABEL(ui->selected_image_label),name); g_free(name);
    prepare_screen(ui); return TRUE;
}

static gboolean animate_previews(gpointer data) {
    AulaLinuxUI *ui=data;
    if(ui->closed) { ui->animation_timer=0; return G_SOURCE_REMOVE; }
    if(!gtk_widget_get_mapped(GTK_WIDGET(ui->window))) return G_SOURCE_CONTINUE;
    GdkSurface *surface=gtk_native_get_surface(GTK_NATIVE(ui->window));
    if(GDK_IS_TOPLEVEL(surface) && (gdk_toplevel_get_state(GDK_TOPLEVEL(surface))&GDK_TOPLEVEL_STATE_MINIMIZED)) return G_SOURCE_CONTINUE;
    gboolean animations=TRUE; g_object_get(gtk_settings_get_default(),"gtk-enable-animations",&animations,NULL);
    const char *page=gtk_stack_get_visible_child_name(ui->stack);
    if(!animations) {
        if(ui->current_frame) set_screen_frame(ui,0);
        if(g_get_monotonic_time()-ui->last_clock_redraw < 60*G_USEC_PER_SEC) return G_SOURCE_CONTINUE;
        ui->last_clock_redraw=g_get_monotonic_time();
    }
    if(!g_strcmp0(page,"home")) {
        if(gtk_widget_get_mapped(ui->home_stage)) stage_redraw(ui->home_stage);
    }
    else if(!g_strcmp0(page,"lighting")) {
        if(gtk_widget_get_mapped(ui->lighting_stage)) stage_redraw(ui->lighting_stage);
        if(gtk_widget_get_mapped(ui->music_stage)) stage_redraw(ui->music_stage);
    }
    else if(!g_strcmp0(page,"screen")) {
        if(ui->display_bytes && ui->display_frames && ui->display_frames->len>1) {
            const unsigned char *bytes=g_bytes_get_data(ui->display_bytes,NULL);
            double duration=0; for(guint i=0;i<ui->display_frames->len;i++) duration+=fmax(bytes[i+1]/500.,.002);
            double time=animations ? fmod((g_get_monotonic_time()-ui->animation_start)/1e6,duration) : 0;
            int index=0;
            while((guint)index+1<ui->display_frames->len && time>=fmax(bytes[index+1]/500.,.002)) { time-=fmax(bytes[index+1]/500.,.002); index++; }
            if(index!=ui->current_frame) set_screen_frame(ui,index);
        }
        stage_redraw(ui->screen_stage);
    }
    return G_SOURCE_CONTINUE;
}

typedef struct { GtkWindow *window; int sent, total; } UploadProgress;
static gboolean upload_progress_idle(gpointer data) {
    UploadProgress *p=data;
    AulaLinuxUI *ui=g_object_get_data(G_OBJECT(p->window),"aula-ui");
    if(ui && !ui->closed && p->total>0) {
        gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(ui->upload_progress),(double)p->sent/p->total);
        char text[64]; snprintf(text,sizeof(text),"%d / %d",p->sent,p->total);
        gtk_progress_bar_set_text(GTK_PROGRESS_BAR(ui->upload_progress),text);
    }
    g_object_unref(p->window); g_free(p); return G_SOURCE_REMOVE;
}
void aula_linux_report_upload_progress(void *context, int sent, int total) {
    if(!context) return;
    UploadProgress *p=g_new(UploadProgress,1); p->window=g_object_ref(context); p->sent=sent; p->total=total;
    g_idle_add(upload_progress_idle,p);
}

typedef struct {
    guint64 reset_target;
    int kind, level, sleep, slot, keymap_layer; gboolean game_enabled;
    LightingState lighting; GBytes *bytes; char result[8192];
    LightingState lighting_before_off;
    gboolean from_tray, tray_turning_off;
    int tray_profile, battery_percent;
    GtkWindow *window;
    uint32_t key_colors[96];
    int key_color_count;
} CommandJob;
static void command_free(gpointer data) { CommandJob *job=data; g_clear_pointer(&job->bytes,g_bytes_unref); g_free(job); }
static void command_worker(GTask *task, gpointer source, gpointer data, GCancellable *cancel) {
    (void)source; (void)cancel; CommandJob *job=data;
    char *out=job->result; int size=sizeof(job->result); LightingState s=job->lighting;
    switch(job->kind) {
        case 1: {
            gsize length; const unsigned char *bytes=g_bytes_get_data(job->bytes,&length);
            aula_linux_upload_display(out,size,bytes,(int)length,job->slot,job->window); break;
        }
        case 2: aula_linux_sync_time(out,size); break;
        case 3: aula_linux_factory_reset(job->reset_target,out,size); break;
        case 4: aula_linux_apply_rgb(out,size,s.mode,s.brightness,s.speed,s.direction,s.colorful,s.color); break;
        case 5: aula_linux_apply_performance(out,size,job->level,job->sleep); break;
        case 6: aula_linux_restore_command(out,size,job->level,job->sleep); break;
        case 7: aula_linux_set_game_mode(out,size,job->game_enabled,job->level,job->sleep); break;
        case 8: aula_linux_query_battery(out,size,&job->battery_percent); break;
        case 9: aula_linux_apply_keymap(out,size,job->keymap_layer); break;
        case 10: aula_linux_apply_per_key(out,size,job->key_colors,job->key_color_count,s.brightness); break;
    }
    g_task_return_boolean(task,!g_str_has_prefix(out,"Error:"));
}
static void command_ready(GObject *object, GAsyncResult *result, gpointer data) {
    (void)object; AulaLinuxUI *ui=data; CommandJob *job=g_task_get_task_data(G_TASK(result));
    if(ui->closed) {
        ui->busy=FALSE;
        g_application_release(G_APPLICATION(ui->app));
        return;
    }
    gboolean success=g_task_propagate_boolean(G_TASK(result),NULL);
    ui->busy=FALSE;
    // Compare before replacing the confirmed state. A quick action must never discard a draft.
    gboolean follow_quick = job->from_tray && lighting_equal(current_lighting(ui),
        ui->has_applied ? ui->applied : ui->launch);
    if(success && job->kind==4) {
        if (job->lighting.mode == 0x80) {
            ui->per_key_brightness = job->lighting.brightness;
        } else {
            ui->applied = job->lighting;
            ui->has_applied = TRUE;
            ui->per_key_brightness = 0;
        }
    }
    if (job->from_tray) {
        g_free(ui->tray_lighting_error);
        ui->tray_lighting_error = success ? NULL : g_strdup(job->result);
        if (success && follow_quick) {
            if (job->lighting.mode == 0x80)
                gtk_spin_button_set_value(GTK_SPIN_BUTTON(ui->rgb_brightness), job->lighting.brightness);
            else
                load_lighting(ui, job->lighting);
            if (job->tray_profile >= 0) {
                ui->selected_profile = job->tray_profile;
                ui->selected_profile_settings = job->lighting;
                ui->has_profile_settings = TRUE;
            }
        }
        if (success && job->tray_turning_off) {
            ui->lighting_before_off = job->lighting_before_off;
            ui->has_lighting_before_off = TRUE;
        }
    }
    if(success && job->kind==10) ui->per_key_brightness=job->lighting.brightness;
    if(success && job->kind==3) {
        ui->has_applied=FALSE;
        ui->per_key_brightness=0;
        ui->has_lighting_before_off=FALSE;
    }
    if(success && job->kind==7) {
        ui->game_mode_enabled=job->game_enabled;
        gtk_button_set_label(GTK_BUTTON(ui->game_mode_button),L(ui->game_mode_enabled ? "Disable Game Mode" : "Enable Game Mode"));
    }
    if (job->kind == 8)
        receive_receiver_battery(ui, success ? job->battery_percent : -1);
    if(job->kind==9) {
        char status[512];
        if (success) g_strlcpy(status, job->result, sizeof(status));
        else format_localized(status, sizeof(status),
            "The %@ layer on the keyboard is unverified. Your local profile is saved. Reconnect the keyboard and apply it again.",
            job->keymap_layer == 0 ? L("Base") : "Fn");
        gtk_label_set_text(GTK_LABEL(ui->keymap_status), status);
    }
    if (job->kind == 9) {
        gtk_widget_set_visible(ui->status_row, FALSE);
    } else if (job->kind != 8) {
        gtk_label_set_text(GTK_LABEL(ui->status_message), job->result[0] ? job->result : L("No output."));
        gtk_widget_set_visible(ui->status_row, TRUE);
    }
    append_log(ui,job->result[0] ? job->result : L("No output."));
    for(int i=0;i<7;i++) if(ui->controls[i]) gtk_widget_set_sensitive(ui->controls[i],TRUE);
    gtk_widget_set_sensitive(ui->language_combo,!ui->reactive_cancel);
    if(job->kind==1) gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(ui->upload_progress),success ? 1 : 0);
    refresh_status(ui);
    if (job->kind == 8) publish_receiver_battery(ui, ui->battery_percent);
    update_lighting_preview(ui); refresh_profiles(ui);
    g_application_release(G_APPLICATION(ui->app));
    if (ui->quit_after_command) { g_application_quit(G_APPLICATION(ui->app)); return; }
    if (!ui->reactive_cancel && !tray_available(ui) && !gtk_widget_get_visible(GTK_WIDGET(ui->window))) {
        mark_window_closed(ui);
        gtk_window_destroy(ui->window);
    }
}
static void start_command_with_settings(AulaLinuxUI *ui, int kind, const CommandJob *tray_job) {
    if(ui->busy || ui->closed) return;
    if((kind<=3 && ui->wired_count<=0) || (kind>=5 && kind<=8 && !receiver_connected(ui))
        || ((kind==4 || kind==9 || kind==10) && !can_configure_keyboard(ui))) return;
    if(kind==1 && !ui->display_bytes) return;
    if (ui->reactive_cancel) {
        if (kind == 8 || tray_job) return;
        if (!ui->reactive_pending_command) ui->reactive_pending_command = kind;
        g_cancellable_cancel(ui->reactive_cancel);
        return;
    }
    CommandJob *job=g_new0(CommandJob,1);
    if (tray_job) *job = *tray_job;
    else job->lighting = current_lighting(ui);
    job->reset_target=ui->reset_target;
    job->kind=kind; job->window=ui->window;
    job->level=current_response_level(ui); job->sleep=current_sleep_time(ui);
    job->game_enabled=!ui->game_mode_enabled;
    if(kind==10) { memcpy(job->key_colors,ui->key_colors,sizeof(job->key_colors)); job->key_color_count=preview_key_count; }
    if(kind==9) job->keymap_layer=selected_index(ui->keymap_layer,0);
    if(kind==1) { job->bytes=g_bytes_ref(ui->display_bytes); job->slot=gtk_spin_button_get_value_as_int(GTK_SPIN_BUTTON(ui->display_slot)); }
    ui->busy=TRUE; update_status_widgets(ui);
    if (kind != 8) {
        gtk_label_set_text(GTK_LABEL(ui->status_message),L("Working…"));
        gtk_widget_set_visible(ui->status_row, TRUE);
    }
    for(int i=0;i<7;i++) if(ui->controls[i]) gtk_widget_set_sensitive(ui->controls[i],FALSE);
    gtk_widget_set_sensitive(ui->language_combo,FALSE);
    update_lighting_preview(ui); refresh_profiles(ui);
    g_application_hold(G_APPLICATION(ui->app));
    GTask *task=g_task_new(ui->window,NULL,command_ready,ui);
    g_task_set_task_data(task,job,command_free); g_task_run_in_thread(task,command_worker); g_object_unref(task);
}
static void start_command(AulaLinuxUI *ui, int kind) {
    start_command_with_settings(ui, kind, NULL);
}
static void reset_confirmed(GObject *object, GAsyncResult *result, gpointer data) {
    AulaLinuxUI *ui=data; GError *error=NULL;
    int answer=gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(object),result,&error);
    if(answer==1 && !ui->closed) on_factory_reset_clicked(NULL,ui);
    g_clear_error(&error); g_object_unref(ui->window);
}
static void confirm_reset(GtkButton *button, gpointer data) {
    (void)button; AulaLinuxUI *ui=data;
    ui->reset_target = aula_linux_reset_target();
    GtkAlertDialog *dialog=gtk_alert_dialog_new("%s",L("Factory Reset Keyboard…"));
    gtk_alert_dialog_set_detail(dialog,L("Clears uploaded screen images and resets keyboard settings changed by this app."));
    const char *buttons[]={L("Cancel"),L("Factory Reset Keyboard"),NULL};
    gtk_alert_dialog_set_buttons(dialog,buttons); gtk_alert_dialog_set_cancel_button(dialog,0);
    g_object_ref(ui->window); gtk_alert_dialog_choose(dialog,ui->window,NULL,reset_confirmed,ui); g_object_unref(dialog);
}
static gboolean window_closing(GtkWindow *window, gpointer data) {
    AulaLinuxUI *ui=data;
    if (tray_available(ui) || ui->reactive_cancel) {
        gtk_widget_set_visible(GTK_WIDGET(window), FALSE);
        return TRUE;
    }
    mark_window_closed(ui);
    return FALSE;
}
static void copy_log(GtkButton *button, gpointer data) {
    (void)button; AulaLinuxUI *ui=data; GtkTextIter start,end;
    gtk_text_buffer_get_bounds(ui->log_buffer,&start,&end);
    char *text=gtk_text_buffer_get_text(ui->log_buffer,&start,&end,FALSE);
    gdk_clipboard_set_text(gtk_widget_get_clipboard(GTK_WIDGET(ui->window)),text); g_free(text);
}

typedef struct { GtkWidget *control; int kind, value; } SegmentAction;
static int segment_value(GtkWidget *control, int kind) {
    if(kind==0) return gtk_spin_button_get_value_as_int(GTK_SPIN_BUTTON(control));
    if(kind==1) return gtk_combo_box_get_active(GTK_COMBO_BOX(control));
    return gtk_switch_get_active(GTK_SWITCH(control));
}
static void segment_clicked(GtkToggleButton *button, gpointer data) {
    SegmentAction *a=data; if(!gtk_toggle_button_get_active(button)) return;
    if(a->kind==0) gtk_spin_button_set_value(GTK_SPIN_BUTTON(a->control),a->value);
    else if(a->kind==1) gtk_combo_box_set_active(GTK_COMBO_BOX(a->control),a->value);
    else gtk_switch_set_active(GTK_SWITCH(a->control),a->value);
}
static void sync_segments(GtkWidget *control, gpointer data) {
    GtkWidget *box=data; int kind=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(box),"kind"));
    int value=segment_value(control,kind);
    for(GtkWidget *child=gtk_widget_get_first_child(box);child;child=gtk_widget_get_next_sibling(child)) {
        if(!GTK_IS_TOGGLE_BUTTON(child)) continue;
        int v=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(child),"value"));
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(child),v==value);
    }
}
static void sync_switch_segments(GObject *object, GParamSpec *pspec, gpointer data) {
    (void)pspec; sync_segments(GTK_WIDGET(object),data);
}
static void free_segment_action(gpointer data, GClosure *closure) { (void)closure; g_free(data); }
static GtkWidget *segments(GtkWidget *control, int kind, const char **labels, int count, int first) {
    GtkWidget *box=hbox_new(0); add_class(box,"linked"); add_class(box,"segments");
    g_object_set_data(G_OBJECT(box),"kind",GINT_TO_POINTER(kind));
    gtk_widget_set_visible(control,FALSE); gtk_box_append(GTK_BOX(box),control);
    GtkToggleButton *group=NULL;
    for(int i=0;i<count;i++) {
        GtkWidget *button=gtk_toggle_button_new_with_label(L(labels[i]));
        gtk_widget_set_hexpand(button,TRUE);
        if(group) gtk_toggle_button_set_group(GTK_TOGGLE_BUTTON(button),group); else group=GTK_TOGGLE_BUTTON(button);
        g_object_set_data(G_OBJECT(button),"value",GINT_TO_POINTER(i+first));
        SegmentAction *action=g_new(SegmentAction,1); *action=(SegmentAction){control,kind,i+first};
        g_signal_connect_data(button,"toggled",G_CALLBACK(segment_clicked),action,free_segment_action,0);
        gtk_box_append(GTK_BOX(box),button);
    }
    if(kind==2) g_signal_connect(control,"notify::active",G_CALLBACK(sync_switch_segments),box);
    else g_signal_connect(control,kind==0?"value-changed":"changed",G_CALLBACK(sync_segments),box);
    sync_segments(control,box); return box;
}
static gboolean page_shortcuts(GtkEventControllerKey *controller, guint key, guint code, GdkModifierType modifiers, gpointer data) {
    (void)controller; (void)code;
    if(!(modifiers&GDK_CONTROL_MASK)) return FALSE;
    GtkListBox *navigation=data;
    if(key>=GDK_KEY_1 && key<=GDK_KEY_9) {
        const char *names[] = {"home", "lighting", "screen", "performance", "settings", "diagnostics", "log", "guide", "keymap"};
        navigate(navigation, names[key-GDK_KEY_1]);
        return TRUE;
    }
    return FALSE;
}
