package funkin.vis.dsp;

import haxe.io.Bytes;
import lime.media.AudioBuffer;
import lime.utils.UInt8Array;

/**
	Decodes only the slice of PCM the analyzer needs out of a `lime.media.AudioBuffer`.

	`SpectralAnalyzer` needs an `fftN`-sized window around the playhead every update. On Lime
	builds that predate `lime_miniaudio` there is no ring buffer hooked into the audio source,
	and a buffer made with `AudioBuffer.fromFileStream()` has no whole-track `data` either.
	This class keeps a window of decoded samples (about a second by default) and refills it
	through `AudioBuffer.readSamples()` once the playhead leaves it. A refill costs one seek
	(a few ms on Vorbis) per window of playback, and the window itself is only
	`sampleRate * frameSize` bytes.

	It also works for fully decoded buffers: `readSamples()` reads straight from `data` there.
**/
class StreamPcmWindow
{
	var buffer:AudioBuffer;
	var frameSize:Int = 4;
	var channels:Int = 2;
	var windowFrames:Int = 0;
	var bytes:Bytes;
	var view:UInt8Array;
	// Sample frame the window starts at, and how many decoded frames it holds
	var startFrame:Int = -1;
	var validFrames:Int = 0;

	public function new(buffer:AudioBuffer, ?windowFrames:Int = 0)
	{
		this.buffer = buffer;

		channels = buffer.channels > 0 ? buffer.channels : 2;
		var bits:Int = buffer.bitsPerSample > 0 ? buffer.bitsPerSample : 16;
		frameSize = Std.int(channels * bits / 8);
		if (frameSize < 1) frameSize = 4;

		var rate:Int = buffer.sampleRate > 0 ? buffer.sampleRate : 44100;
		this.windowFrames = windowFrames > 0 ? windowFrames : rate;
		ensureCapacity(this.windowFrames);
	}

	public function dispose():Void
	{
		buffer = null;
		bytes = null;
		view = null;
		validFrames = 0;
		startFrame = -1;
	}

	/**
		PCM for `frames` sample frames starting at `frame`, laid out as `AudioBuffer.data` is
		(channels interleaved, signed 16-bit little-endian), or `null` when nothing is left.
	**/
	public function segment(frame:Int, frames:Int):UInt8Array
	{
		if (buffer == null || view == null || frames < 1) return null;
		if (frame < 0) frame = 0;
		if (frames > windowFrames) ensureCapacity(frames);

		if (!covers(frame, frames))
		{
			fill(frame, frames);
			if (validFrames < 1 || !covers(frame, frames)) return null;
		}

		var offset:Int = frame - startFrame;
		var available:Int = Std.int(Math.min(frames, validFrames - offset));
		var from:Int = offset * frameSize;
		return view.subarray(from, from + available * frameSize);
	}

	inline function covers(frame:Int, frames:Int):Bool
	{
		return startFrame >= 0 && frame >= startFrame && frame + frames <= startFrame + validFrames;
	}

	function ensureCapacity(frames:Int):Void
	{
		if (frames < 1) frames = 1;
		if (bytes != null && windowFrames >= frames) return;

		windowFrames = frames;
		bytes = Bytes.alloc(windowFrames * frameSize);
		view = UInt8Array.fromBytes(bytes);
		validFrames = 0;
		startFrame = -1;
	}

	function fill(frame:Int, frames:Int):Void
	{
		var want:Int = frames > windowFrames ? frames : windowFrames;
		if (want > windowFrames) ensureCapacity(want);

		var total:Int = totalFrames();
		var count:Int = want;
		if (total > 0 && frame + count > total) count = total - frame;

		startFrame = frame;
		validFrames = 0;
		if (count < 1) return;

		var got:Int = buffer.readSamples(frame, count, bytes, 0);
		if (got > 0) validFrames = got;
	}

	function totalFrames():Int
	{
		var duration:Float = buffer.duration;
		if (duration <= 0 || buffer.sampleRate <= 0) return 0;
		return Std.int(Math.ceil(duration / 1000 * buffer.sampleRate));
	}
}
