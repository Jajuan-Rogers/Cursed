#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/pixfmt.h>
#include <libavutil/rational.h>
#include <libswscale/swscale.h>
#define MEDIA_MAX_DIM 16384
#define MEDIA_MAX_PIXELS ((size_t)(256u * 1024u * 1024u) / 4u)
typedef struct MediaDecoder MediaDecoder;
struct MediaDecoder {
    AVFormatContext *fmt;
    AVCodecContext *codec;
    AVFrame *frame;
    AVPacket *pkt;
    struct SwsContext *sws;
    int stream_index, src_w, src_h, width, height, flushing, frame_index, has_pending_pkt;
    enum AVPixelFormat src_fmt;
    AVRational time_base;
    double fps, duration, base_pts;
};
static int resolve_dimensions(MediaDecoder *d, int *tw, int *th) {
    if (!d || !tw || !th || d->src_w <= 0 || d->src_h <= 0) return -1;
    if (*tw <= 0 || *th <= 0) { *tw = d->src_w; *th = d->src_h; }
    if (*tw <= 0 || *th <= 0) return -1;
    if (*tw > MEDIA_MAX_DIM || *th > MEDIA_MAX_DIM || *tw > INT_MAX / 4) return -1;
    if ((size_t)(*tw) * (size_t)(*th) > MEDIA_MAX_PIXELS) return -1;
    return 0;
}
MediaDecoder *media_open(const char *path, int target_w, int target_h) {
    AVFormatContext *fmt = NULL;
    AVCodecContext *codec = NULL;
    MediaDecoder *d = NULL;
    const AVCodec *decoder = NULL;
    AVStream *st = NULL;
    enum AVPixelFormat src_fmt;
    double fps = 0.0, duration = 0.0;
    int idx, is_image = 0;
    if (!path || !*path) return NULL;
    if (avformat_open_input(&fmt, path, NULL, NULL) < 0) goto fail;
    if (avformat_find_stream_info(fmt, NULL) < 0) goto fail;
    idx = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, &decoder, 0);
    if (idx < 0 || !decoder) goto fail;
    st = fmt->streams[idx];
    codec = avcodec_alloc_context3(decoder);
    if (!codec || avcodec_parameters_to_context(codec, st->codecpar) < 0
        || avcodec_open2(codec, decoder, NULL) < 0) goto fail;
    d = (MediaDecoder *)calloc(1, sizeof(*d));
    if (!d) goto fail;
    d->fmt = fmt; d->codec = codec; d->stream_index = idx;
    d->src_w = codec->width > 0 ? codec->width : st->codecpar->width;
    d->src_h = codec->height > 0 ? codec->height : st->codecpar->height;
    src_fmt = codec->pix_fmt;
    if (src_fmt == AV_PIX_FMT_NONE) src_fmt = (enum AVPixelFormat)st->codecpar->format;
    if (d->src_w <= 0 || d->src_h <= 0 || src_fmt == AV_PIX_FMT_NONE) goto fail;
    d->src_fmt = src_fmt; d->time_base = st->time_base;
    d->frame = av_frame_alloc(); d->pkt = av_packet_alloc();
    if (!d->frame || !d->pkt) goto fail;
    if (fmt->iformat && fmt->iformat->name) {
        const char *n = fmt->iformat->name;
        if (strstr(n, "image2") || strstr(n, "png_pipe") || strstr(n, "jpeg_pipe")
            || strstr(n, "webp_pipe")) is_image = 1;
    }
    if (!is_image) {
        AVRational fr = av_guess_frame_rate(fmt, st, NULL);
        if (fr.num > 0 && fr.den > 0) fps = av_q2d(fr);
        if (fmt->duration != AV_NOPTS_VALUE && fmt->duration > 0)
            duration = (double)fmt->duration / (double)AV_TIME_BASE;
        else if (st->duration != AV_NOPTS_VALUE && st->duration > 0
            && st->time_base.num > 0 && st->time_base.den > 0)
            duration = (double)st->duration * av_q2d(st->time_base);
    }
    d->fps = fps; d->duration = duration;
    if (resolve_dimensions(d, &target_w, &target_h) < 0) goto fail;
    d->sws = sws_getContext(d->src_w, d->src_h, d->src_fmt, target_w, target_h,
        AV_PIX_FMT_RGBA, SWS_BILINEAR, NULL, NULL, NULL);
    if (!d->sws) goto fail;
    d->width = target_w; d->height = target_h;
    return d;
fail:
    if (d) {
        if (d->frame) av_frame_free(&d->frame);
        if (d->pkt) av_packet_free(&d->pkt);
        if (d->codec) avcodec_free_context(&d->codec);
        if (d->fmt) avformat_close_input(&d->fmt);
        free(d);
    } else {
        if (codec) avcodec_free_context(&codec);
        if (fmt) avformat_close_input(&fmt);
    }
    return NULL;
}
int media_resize(MediaDecoder *d, int target_w, int target_h) {
    struct SwsContext *next;
    if (!d || !d->sws || resolve_dimensions(d, &target_w, &target_h) < 0) return -1;
    if (target_w == d->width && target_h == d->height) return 0;
    next = sws_getContext(d->src_w, d->src_h, d->src_fmt, target_w, target_h,
        AV_PIX_FMT_RGBA, SWS_BILINEAR, NULL, NULL, NULL);
    if (!next) return -1;
    sws_freeContext(d->sws); d->sws = next;
    d->width = target_w; d->height = target_h;
    return 0;
}
int media_src_width(MediaDecoder *d) { return d ? d->src_w : 0; }
int media_src_height(MediaDecoder *d) { return d ? d->src_h : 0; }
int media_width(MediaDecoder *d) { return d ? d->width : 0; }
int media_height(MediaDecoder *d) { return d ? d->height : 0; }
double media_fps(MediaDecoder *d) { return d ? d->fps : 0.0; }
double media_duration(MediaDecoder *d) { return d ? d->duration : 0.0; }
static int decode_next_frame(MediaDecoder *d, uint8_t *out_rgba, double *out_pts, int skip_scale) {
    int send_eagain = 0;
    if (!d || !d->codec || !d->fmt || !d->frame || !d->pkt) return -1;
    if (!skip_scale && !out_rgba) return -1;
    if (out_pts) *out_pts = 0.0;
    for (;;) {
        int ret = avcodec_receive_frame(d->codec, d->frame);
        if (ret == 0) {
            int64_t ts = d->frame->best_effort_timestamp;
            double pts;
            if (!skip_scale) {
                uint8_t *dst_data[4] = { out_rgba, NULL, NULL, NULL };
                int dst_linesize[4] = { d->width * 4, 0, 0, 0 };
                int fw = d->frame->width;
                int fh = d->frame->height;
                enum AVPixelFormat ffmt = (enum AVPixelFormat)d->frame->format;
                if (fw <= 0 || fh <= 0 || ffmt == AV_PIX_FMT_NONE) {
                    av_frame_unref(d->frame);
                    return -1;
                }
                if (!d->sws || fw != d->src_w || fh != d->src_h || ffmt != d->src_fmt) {
                    struct SwsContext *next = sws_getContext(fw, fh, ffmt,
                        d->width, d->height, AV_PIX_FMT_RGBA, SWS_BILINEAR,
                        NULL, NULL, NULL);
                    if (!next) {
                        av_frame_unref(d->frame);
                        return -1;
                    }
                    if (d->sws) sws_freeContext(d->sws);
                    d->sws = next;
                    d->src_w = fw;
                    d->src_h = fh;
                    d->src_fmt = ffmt;
                }
                if (sws_scale(d->sws, (const uint8_t *const *)d->frame->data,
                        d->frame->linesize, 0, fh, dst_data, dst_linesize) < 0) {
                    av_frame_unref(d->frame);
                    return -1;
                }
            }
            if (ts == AV_NOPTS_VALUE) ts = d->frame->pts;
            if (ts != AV_NOPTS_VALUE && d->time_base.num > 0 && d->time_base.den > 0)
                pts = (double)ts * av_q2d(d->time_base);
            else if (d->fps > 0.0) pts = d->base_pts + (double)d->frame_index / d->fps;
            else pts = d->base_pts;
            d->frame_index++;
            av_frame_unref(d->frame);
            if (out_pts) *out_pts = pts;
            return 1;
        }
        if (ret == AVERROR_EOF) return 0;
        if (ret == AVERROR(EAGAIN)) {
            if (d->flushing) return 0;
            if (!d->has_pending_pkt) {
                int rret = av_read_frame(d->fmt, d->pkt);
                if (rret == AVERROR_EOF) {
                    int sret = avcodec_send_packet(d->codec, NULL);
                    d->flushing = 1;
                    if (sret < 0 && sret != AVERROR_EOF) return -1;
                    continue;
                }
                if (rret < 0) {
                    av_packet_unref(d->pkt);
                    return -1;
                }
                if (d->pkt->stream_index != d->stream_index) {
                    av_packet_unref(d->pkt);
                    continue;
                }
                d->has_pending_pkt = 1;
            }
            {
                int sret = avcodec_send_packet(d->codec, d->pkt);
                if (sret == AVERROR(EAGAIN)) {
                    if (++send_eagain > 1) return -1;
                    continue;
                }
                av_packet_unref(d->pkt);
                d->has_pending_pkt = 0;
                send_eagain = 0;
                if (sret < 0) return -1;
            }
            continue;
        }
        return -1;
    }
}
int media_next_frame(MediaDecoder *d, uint8_t *out_rgba, double *out_pts) {
    if (!d || !out_rgba) return -1;
    return decode_next_frame(d, out_rgba, out_pts, 0);
}
int media_skip_frame(MediaDecoder *d, double *out_pts) {
    if (!d) return -1;
    return decode_next_frame(d, NULL, out_pts, 1);
}
int media_seek(MediaDecoder *d, double seconds) {
    const double max_sec = (double)(INT64_MAX / AV_TIME_BASE) - 1.0;
    int64_t ts;
    if (!d || !d->fmt || !isfinite(seconds)) return -1;
    if (seconds <= 0.0) seconds = 0.0;
    if (isfinite(d->duration) && d->duration > 0.0 && seconds > d->duration)
        seconds = d->duration;
    if (seconds > max_sec) seconds = max_sec;
    ts = (int64_t)(seconds * (double)AV_TIME_BASE);
    if (av_seek_frame(d->fmt, -1, ts, AVSEEK_FLAG_BACKWARD) < 0) return -1;
    avcodec_flush_buffers(d->codec);
    if (d->pkt) av_packet_unref(d->pkt);
    d->has_pending_pkt = 0;
    if (d->frame) av_frame_unref(d->frame);
    d->flushing = 0; d->frame_index = 0; d->base_pts = seconds;
    return 0;
}
void media_close(MediaDecoder *d) {
    if (!d) return;
    if (d->sws) sws_freeContext(d->sws);
    if (d->frame) av_frame_free(&d->frame);
    if (d->pkt) {
        av_packet_unref(d->pkt);
        av_packet_free(&d->pkt);
    }
    d->has_pending_pkt = 0;
    if (d->codec) avcodec_free_context(&d->codec);
    if (d->fmt) avformat_close_input(&d->fmt);
    free(d);
}
