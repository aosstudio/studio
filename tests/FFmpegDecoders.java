import org.bytedeco.ffmpeg.avcodec.AVCodec;
import org.bytedeco.ffmpeg.avcodec.AVCodecContext;
import org.bytedeco.ffmpeg.avcodec.AVCodecParserContext;
import org.bytedeco.ffmpeg.avutil.AVDictionary;
import org.bytedeco.ffmpeg.global.avcodec;
import org.bytedeco.ffmpeg.global.avutil;
import org.bytedeco.ffmpeg.global.swresample;
import org.bytedeco.ffmpeg.global.swscale;

class FFmpegDecoders {
    public static void main(String[] args) {
        String version = avutil.av_version_info().getString();
        if (!version.startsWith("7.1.1")) {
            throw new AssertionError("Unexpected FFmpeg runtime version " + version);
        }
        if (swscale.swscale_version() == 0 || swresample.swresample_version() == 0) {
            throw new AssertionError("Failed to load the conversion libraries");
        }
        for (String decoder : new String[] {"libaom-av1", "vp8", "vp9", "vvc", "opus"}) {
            AVCodec codec = avcodec.avcodec_find_decoder_by_name(decoder);
            if (codec == null) {
                throw new AssertionError("Missing decoder " + decoder);
            }
            AVCodecParserContext parser = avcodec.av_parser_init(codec.id());
            if (parser == null) {
                throw new AssertionError("Missing parser for " + decoder);
            }
            avcodec.av_parser_close(parser);
            AVCodecContext context = avcodec.avcodec_alloc_context3(codec);
            if (context == null) {
                throw new AssertionError("Could not allocate a context for " + decoder);
            }
            try {
                int result = avcodec.avcodec_open2(context, codec, (AVDictionary) null);
                if (result < 0) {
                    throw new AssertionError("Could not open " + decoder + " (" + result + ")");
                }
            } finally {
                avcodec.avcodec_free_context(context);
            }
            System.out.println("FFmpeg JNI initialized decoder and parser for " + decoder);
        }
    }
}
