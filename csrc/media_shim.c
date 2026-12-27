#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/dict.h>
#include <libavutil/log.h>
#include <libavutil/mathematics.h>
#include <libavutil/pixdesc.h>
#include <libavutil/pixfmt.h>
#include <libavutil/rational.h>
#include <libswscale/swscale.h>
#define MEDIA_MAX_DIM 16384
#define MEDIA_MAX_PIXELS ((size_t)(256u * 1024u * 1024u) / 4u)
#define MEDIA_MAX_INVALID 64
#define MEDIA_MAX_KEY_WAIT 600
#define MEDIA_DEFAULT_PROTOCOLS "file"
typedef struct MediaDecoder MediaDecoder;
struct MediaDecoder {
    AVFormatContext *fmt;
    AVCodecContext *codec;
    AVFrame *frame;
    AVPacket *pkt;
    struct SwsContext *sws;
    int stream_index, src_w, src_h, width, height, flushing, frame_index, has_pending_pkt;
    int has_decoded_frame, invalid_count, key_wait, sws_coeff;
    enum AVColorRange sws_range;
    enum AVPixelFormat src_fmt;
    AVRational time_base;
    int64_t start_ts;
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
static int is_still_demuxer(const char *names) {
    static const char suffix[] = "_pipe";
    const size_t suffix_len = sizeof(suffix) - 1;
    while (names && *names) {
        size_t len = strcspn(names, ",");
        if (len == 6 && !strncmp(names, "image2", 6)) return 1;
        if (len >= suffix_len && !strncmp(names + len - suffix_len, suffix, suffix_len)) return 1;
        names += len;
        if (*names == ',') names++;
    }
    return 0;
}
static int64_t stream_start_ts(const AVFormatContext *fmt, const AVStream *st) {
    int64_t start = st->start_time;
    if (start == AV_NOPTS_VALUE && fmt->start_time != AV_NOPTS_VALUE
        && st->time_base.num > 0 && st->time_base.den > 0)
        start = av_rescale_q(fmt->start_time, AV_TIME_BASE_Q, st->time_base);
    return start == AV_NOPTS_VALUE ? 0 : start;
}
static int resolve_coeff(const MediaDecoder *d, enum AVColorSpace cs, int w, int h) {
    if (cs == AVCOL_SPC_UNSPECIFIED) cs = d->codec->colorspace;
    switch (cs) {
    case AVCOL_SPC_BT709: return SWS_CS_ITU709;
    case AVCOL_SPC_FCC: return SWS_CS_FCC;
    case AVCOL_SPC_BT470BG:
    case AVCOL_SPC_SMPTE170M: return SWS_CS_ITU601;
    case AVCOL_SPC_SMPTE240M: return SWS_CS_SMPTE240M;
    case AVCOL_SPC_BT2020_NCL:
    case AVCOL_SPC_BT2020_CL: return SWS_CS_BT2020;
    default: return (h >= 720 || w >= 1280) ? SWS_CS_ITU709 : SWS_CS_ITU601;
    }
}
static struct SwsContext *create_scaler(int w, int h, enum AVPixelFormat fmt,
        int tw, int th, int coeff, enum AVColorRange range) {
    const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(fmt);
    int *inv_table, *table;
    int src_range, dst_range, brightness, contrast, saturation;
    struct SwsContext *sws = sws_getContext(w, h, fmt, tw, th, AV_PIX_FMT_RGBA,
        SWS_BILINEAR, NULL, NULL, NULL);
    if (!sws || !desc || (desc->flags & (AV_PIX_FMT_FLAG_RGB | AV_PIX_FMT_FLAG_PAL))) return sws;
    /* swscale already defaults gray and yuvj sources to full range; only an
     * explicit tag may override that. */
    if (sws_getColorspaceDetails(sws, &inv_table, &src_range, &table, &dst_range,
            &brightness, &contrast, &saturation) < 0) return sws;
    if (range == AVCOL_RANGE_JPEG) src_range = 1;
    else if (range == AVCOL_RANGE_MPEG) src_range = 0;
    (void)sws_setColorspaceDetails(sws, sws_getCoefficients(coeff), src_range,
        sws_getCoefficients(coeff), 1, brightness, contrast, saturation);
    return sws;
}
MediaDecoder *media_open_ex(const char *path, int target_w, int target_h,
        const char *protocol_whitelist) {
    AVDictionary *opts = NULL;
    AVFormatContext *fmt = NULL;
    AVCodecContext *codec = NULL;
    MediaDecoder *d = NULL;
    const AVCodec *decoder = NULL;
    AVStream *st = NULL;
    enum AVPixelFormat src_fmt;
    double fps = 0.0, duration = 0.0;
    int idx, ret, is_image;
    if (!path || !*path) return NULL;
    /* FFmpeg logs to stderr, which would draw over an active TUI. */
    if (!getenv("CURSED_FFMPEG_LOG")) av_log_set_level(AV_LOG_QUIET);
    if (!protocol_whitelist || !*protocol_whitelist) protocol_whitelist = MEDIA_DEFAULT_PROTOCOLS;
    ret = av_dict_set(&opts, "protocol_whitelist", protocol_whitelist, 0);
    if (ret >= 0) ret = avformat_open_input(&fmt, path, NULL, &opts);
    av_dict_free(&opts);
    if (ret < 0) goto fail;
    if (avformat_find_stream_info(fmt, NULL) < 0) goto fail;
    idx = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, &decoder, 0);
    if (idx < 0 || !decoder) goto fail;
    st = fmt->streams[idx];
    is_image = fmt->iformat && is_still_demuxer(fmt->iformat->name);
    codec = avcodec_alloc_context3(decoder);
    if (!codec || avcodec_parameters_to_context(codec, st->codecpar) < 0) goto fail;
    /* Frame threading delays output by one frame per thread, so it is only used
     * for video codecs that offer nothing else. */
    codec->thread_count = 0;
    if (is_image || (decoder->capabilities & AV_CODEC_CAP_SLICE_THREADS))
        codec->thread_type = FF_THREAD_SLICE;
    if (avcodec_open2(codec, decoder, NULL) < 0) goto fail;
    d = (MediaDecoder *)calloc(1, sizeof(*d));
    if (!d) goto fail;
    d->fmt = fmt; d->codec = codec; d->stream_index = idx;
    d->src_w = codec->width > 0 ? codec->width : st->codecpar->width;
    d->src_h = codec->height > 0 ? codec->height : st->codecpar->height;
    src_fmt = codec->pix_fmt;
    if (src_fmt == AV_PIX_FMT_NONE) src_fmt = (enum AVPixelFormat)st->codecpar->format;
    if (d->src_w <= 0 || d->src_h <= 0 || src_fmt == AV_PIX_FMT_NONE) goto fail;
    d->src_fmt = src_fmt; d->time_base = st->time_base;
    d->start_ts = stream_start_ts(fmt, st);
    d->frame = av_frame_alloc(); d->pkt = av_packet_alloc();
    if (!d->frame || !d->pkt) goto fail;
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
    d->sws_coeff = resolve_coeff(d, AVCOL_SPC_UNSPECIFIED, d->src_w, d->src_h);
    d->sws_range = codec->color_range;
    d->sws = create_scaler(d->src_w, d->src_h, d->src_fmt, target_w, target_h,
        d->sws_coeff, d->sws_range);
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
MediaDecoder *media_open(const char *path, int target_w, int target_h) {
    return media_open_ex(path, target_w, target_h, NULL);
}
int media_resize(MediaDecoder *d, int target_w, int target_h) {
    struct SwsContext *next;
    if (!d || !d->sws || resolve_dimensions(d, &target_w, &target_h) < 0) return -1;
    if (target_w == d->width && target_h == d->height) return 0;
    next = create_scaler(d->src_w, d->src_h, d->src_fmt, target_w, target_h,
        d->sws_coeff, d->sws_range);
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
static void drop_decoded_frame(MediaDecoder *d) {
    if (d->frame) av_frame_unref(d->frame);
    d->has_decoded_frame = 0;
}
static int scale_decoded_frame(MediaDecoder *d, uint8_t *out_rgba) {
    const AVFrame *f = d->frame;
    uint8_t *dst_data[4] = { out_rgba, NULL, NULL, NULL };
    int dst_linesize[4] = { d->width * 4, 0, 0, 0 };
    enum AVPixelFormat fmt = (enum AVPixelFormat)f->format;
    enum AVColorRange range = f->color_range;
    int coeff;
    if (f->width <= 0 || f->height <= 0 || fmt == AV_PIX_FMT_NONE) return -1;
    if (range == AVCOL_RANGE_UNSPECIFIED) range = d->codec->color_range;
    coeff = resolve_coeff(d, f->colorspace, f->width, f->height);
    if (!d->sws || f->width != d->src_w || f->height != d->src_h || fmt != d->src_fmt
        || coeff != d->sws_coeff || range != d->sws_range) {
        struct SwsContext *next = create_scaler(f->width, f->height, fmt,
            d->width, d->height, coeff, range);
        if (!next) return -1;
        if (d->sws) sws_freeContext(d->sws);
        d->sws = next;
        d->src_w = f->width; d->src_h = f->height; d->src_fmt = fmt;
        d->sws_coeff = coeff; d->sws_range = range;
    }
    return sws_scale(d->sws, (const uint8_t *const *)f->data, f->linesize, 0,
        f->height, dst_data, dst_linesize) < 0 ? -1 : 0;
}
static double decoded_frame_pts(const MediaDecoder *d) {
    int64_t ts = d->frame->best_effort_timestamp;
    double pts;
    if (ts == AV_NOPTS_VALUE) ts = d->frame->pts;
    if (ts == AV_NOPTS_VALUE || d->time_base.num <= 0 || d->time_base.den <= 0)
        return d->fps > 0.0 ? d->base_pts + (double)d->frame_index / d->fps : d->base_pts;
    /* Subtracting as doubles cannot overflow for hostile timestamps. */
    pts = ((double)ts - (double)d->start_ts) * av_q2d(d->time_base);
    if (pts < 0.0 && pts > -(d->fps > 0.0 ? 1.0 / d->fps : 0.001)) pts = 0.0;
    return pts;
}
static int decode_next_frame(MediaDecoder *d, uint8_t *out_rgba, double *out_pts, int skip_scale) {
    int send_eagain = 0;
    if (!d || !d->codec || !d->fmt || !d->frame || !d->pkt) return -1;
    if (!skip_scale && !out_rgba) return -1;
    if (out_pts) *out_pts = 0.0;
    drop_decoded_frame(d);
    for (;;) {
        int ret = avcodec_receive_frame(d->codec, d->frame);
        if (ret == 0) {
            double pts = decoded_frame_pts(d);
            d->invalid_count = 0;
            d->frame_index++;
            if (!skip_scale && scale_decoded_frame(d, out_rgba) < 0) {
                drop_decoded_frame(d);
                return -1;
            }
            d->has_decoded_frame = 1;
            if (out_pts) *out_pts = pts;
            return 1;
        }
        if (ret == AVERROR_EOF) return 0;
        if (ret == AVERROR_INVALIDDATA) {
            if (++d->invalid_count > MEDIA_MAX_INVALID) return -1;
            continue;
        }
        if (ret == AVERROR(EAGAIN)) {
            if (d->flushing) return 0;
            if (!d->has_pending_pkt) {
                int rret = av_read_frame(d->fmt, d->pkt);
                if (rret == AVERROR_EOF) {
                    int sret = avcodec_send_packet(d->codec, NULL);
                    d->flushing = 1;
                    if (sret < 0 && sret != AVERROR_EOF && sret != AVERROR_INVALIDDATA) return -1;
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
                if (d->pkt->flags & AV_PKT_FLAG_KEY) d->key_wait = 0;
                if (d->key_wait > 0) {
                    d->key_wait--;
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
                if (sret == AVERROR_INVALIDDATA) {
                    if (++d->invalid_count > MEDIA_MAX_INVALID) return -1;
                } else if (sret < 0) return -1;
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
int media_scale_current_frame(MediaDecoder *d, uint8_t *out_rgba) {
    if (!d || !out_rgba || !d->codec || !d->frame || !d->has_decoded_frame) return -1;
    return scale_decoded_frame(d, out_rgba);
}
int media_seek(MediaDecoder *d, double seconds) {
    /* Largest double below INT64_MAX, so the cast is always defined. */
    const double max_ts = 9223372036854774784.0;
    double target;
    if (!d || !d->fmt || !isfinite(seconds)) return -1;
    if (d->time_base.num <= 0 || d->time_base.den <= 0) return -1;
    if (seconds <= 0.0) seconds = 0.0;
    if (isfinite(d->duration) && d->duration > 0.0 && seconds > d->duration)
        seconds = d->duration;
    target = rint(seconds / av_q2d(d->time_base)) + (double)d->start_ts;
    /* These demuxers seek by DTS, which runs ahead of the first PTS when frames
     * are reordered; aim well before it so the opening keyframe is kept. */
    if (seconds <= 0.0 && d->fmt->iformat && (d->fmt->iformat->flags & AVFMT_TS_DISCONT))
        target -= 10.0 / av_q2d(d->time_base);
    if (target > max_ts) target = max_ts;
    if (target < -max_ts) target = -max_ts;
    if (av_seek_frame(d->fmt, d->stream_index, (int64_t)target, AVSEEK_FLAG_BACKWARD) < 0) return -1;
    avcodec_flush_buffers(d->codec);
    if (d->pkt) av_packet_unref(d->pkt);
    d->has_pending_pkt = 0;
    drop_decoded_frame(d);
    d->flushing = 0; d->frame_index = 0; d->invalid_count = 0; d->base_pts = seconds;
    /* Without a keyframe index a seek can land mid-GOP, where some decoders
     * would emit frames built on missing references. */
    d->key_wait = seconds > 0.0 ? MEDIA_MAX_KEY_WAIT : 0;
    return 0;
}
void media_close(MediaDecoder *d) {
    if (!d) return;
    if (d->sws) sws_freeContext(d->sws);
    if (d->frame) av_frame_free(&d->frame);
    d->has_decoded_frame = 0;
    if (d->pkt) {
        av_packet_unref(d->pkt);
        av_packet_free(&d->pkt);
    }
    d->has_pending_pkt = 0;
    if (d->codec) avcodec_free_context(&d->codec);
    if (d->fmt) avformat_close_input(&d->fmt);
    free(d);
}
