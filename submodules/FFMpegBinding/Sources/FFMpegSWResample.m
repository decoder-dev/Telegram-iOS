#import <FFMpegBinding/FFMpegSWResample.h>

#import <FFMpegBinding/FFMpegAVFrame.h>

#import "libavformat/avformat.h"
#import "libavcodec/avcodec.h"
#import "libswresample/swresample.h"

@interface FFMpegSWResample () {
    int _sourceSampleRate;
    FFMpegAVSampleFormat _sourceSampleFormat;
    int _destinationChannelCount;
    int _destinationSampleRate;
    FFMpegAVSampleFormat _destinationSampleFormat;

    int _currentSourceChannelCount;

    SwrContext *_context;
    void *_buffer;
    int _bufferSize;
}

@end

@implementation FFMpegSWResample

- (instancetype)initWithSourceChannelCount:(NSInteger)sourceChannelCount sourceSampleRate:(NSInteger)sourceSampleRate sourceSampleFormat:(enum FFMpegAVSampleFormat)sourceSampleFormat destinationChannelCount:(NSInteger)destinationChannelCount destinationSampleRate:(NSInteger)destinationSampleRate destinationSampleFormat:(enum FFMpegAVSampleFormat)destinationSampleFormat {
    self = [super init];
    if (self != nil) {
        _sourceSampleRate = (int)sourceSampleRate;
        _sourceSampleFormat = sourceSampleFormat;
        _destinationChannelCount = (int)destinationChannelCount;
        _destinationSampleRate = (int)destinationSampleRate;
        _destinationSampleFormat = destinationSampleFormat;

        _currentSourceChannelCount = -1;
    }
    return self;
}

- (void)dealloc {
    if (_context) {
        swr_free(&_context);
    }
    if (_buffer) {
        free(_buffer);
    }
}

- (void)reset {
    swr_free(&_context);
    _currentSourceChannelCount = -1;
}

- (void)resetContextForChannelCount:(int)channelCount {
    [self reset];

    #if LIBAVFORMAT_VERSION_MAJOR >= 59
    AVChannelLayout channelLayoutIn;
    av_channel_layout_default(&channelLayoutIn, channelCount);
    
    AVChannelLayout channelLayoutOut;
    av_channel_layout_default(&channelLayoutOut, _destinationChannelCount);
    
    int result = swr_alloc_set_opts2(
        &_context,
        &channelLayoutOut,
        (enum AVSampleFormat)_destinationSampleFormat,
        (int)_destinationSampleRate,
        &channelLayoutIn,
        (enum AVSampleFormat)_sourceSampleFormat,
        (int)_sourceSampleRate,
        0,
        NULL
    );
    av_channel_layout_uninit(&channelLayoutIn);
    av_channel_layout_uninit(&channelLayoutOut);
    if (result < 0) {
        return;
    }
    #else
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Wdeprecated-declarations"
    _context = swr_alloc_set_opts(NULL,
                                  av_get_default_channel_layout((int)_destinationChannelCount),
                                  (enum AVSampleFormat)_destinationSampleFormat,
                                  (int)_destinationSampleRate,
                                  av_get_default_channel_layout(channelCount),
                                  (enum AVSampleFormat)_sourceSampleFormat,
                                  (int)_sourceSampleRate,
                                  0,
                                  NULL);
    #pragma clang diagnostic pop
    #endif
    if (!_context || swr_init(_context) < 0) {
        [self reset];
        return;
    }
    _currentSourceChannelCount = channelCount;
}

- (NSData * _Nullable)resample:(FFMpegAVFrame *)frame {
    AVFrame *frameImpl = (AVFrame *)[frame impl];
    if (!frameImpl || !frameImpl->extended_data || frameImpl->nb_samples <= 0 ||
        frameImpl->nb_samples > 8 * 1024 * 1024 || _destinationChannelCount <= 0 ||
        _destinationSampleRate <= 0 || _destinationSampleFormat != FFMPEG_AV_SAMPLE_FMT_S16) {
        return nil;
    }

#if LIBAVFORMAT_VERSION_MAJOR >= 59
    int numChannels = frameImpl->ch_layout.nb_channels;
#else
    int numChannels = frameImpl->channels;
#endif
    int rate = frameImpl->sample_rate > 0 ? frameImpl->sample_rate : _sourceSampleRate;
    if (numChannels <= 0 || rate <= 0 || frameImpl->format < 0 || frameImpl->format >= AV_SAMPLE_FMT_NB) {
        return nil;
    }
    if (numChannels != _currentSourceChannelCount || rate != _sourceSampleRate || frameImpl->format != (int)_sourceSampleFormat) {
        _sourceSampleRate = rate;
        _sourceSampleFormat = (enum FFMpegAVSampleFormat)frameImpl->format;
        [self resetContextForChannelCount:numChannels];
    }

    if (!_context) {
        return nil;
    }

    // Let the active resampler account for fractional rates and buffered samples.
    int outSamples = swr_get_out_samples(_context, frameImpl->nb_samples);
    // Cap at 8M samples per frame: ~10× larger than any legitimate codec
    // frame × resample ratio, bounds the per-frame buffer to ~32 MB (s16 stereo),
    // and rejects pathological inputs (e.g. 1 Hz source with a 65 KB FLAC block).
    if (outSamples <= 0 || outSamples > 8 * 1024 * 1024) {
        return nil;
    }

    int bufSize = av_samples_get_buffer_size(NULL,
                                             (int)_destinationChannelCount,
                                             (int)outSamples,
                                             (enum AVSampleFormat)_destinationSampleFormat,
                                             1);
    if (bufSize <= 0) {
        return nil;
    }

    if (!_buffer || _bufferSize < bufSize) {
        void *newBuffer = realloc(_buffer, bufSize);
        if (!newBuffer) {
            return nil;
        }
        _buffer = newBuffer;
        _bufferSize = bufSize;
    }

    Byte *outbuf[2] = { _buffer, 0 };

    int numFrames = swr_convert(_context,
                                outbuf,
                                (int)outSamples,
                                (const uint8_t **)frameImpl->extended_data,
                                frameImpl->nb_samples);
    if (numFrames <= 0) {
        return nil;
    }
    
    size_t length = (size_t)numFrames * _destinationChannelCount * sizeof(int16_t);
    if (length > (size_t)bufSize) {
        return nil;
    }
    return [[NSData alloc] initWithBytes:_buffer length:length];
}

@end
