// Engine_Charpente -- eight bars raised into a piece.
//
// THE LAYERS. Four strips, one per layer (rhythm, bass, chords, melody),
// each loops a region of a buffer: two read heads, so that a jump to
// another place in the loop crossfades in 6 ms instead of clicking. Each
// strip has a gain, a low-pass (24 dB, a little resonance), a high-pass, a
// reverb send and a playback rate, and each of these moves on a ramp the
// script asks for (`ramp`): a filter opens over a build in one command, a
// tape stop is the rate going to zero.
//
// THE TAPE. A recorder writes the input (the microphone, or one of the
// demo band's instruments) into a free buffer, from a little before the
// loop to a little after it. While it records it finds the onsets (an FFT
// of 512, rcomplex) and sends each one with its peak and the peaks of three
// bands (under 160 Hz, around 1.8 kHz, over 6 kHz): the script slices the
// rhythm layer at these onsets for its rolls, stutters and half-time bars.
// It also sends the outline of what it heard, 128 peaks per loop.
//
// THE EAR HEARS A QUIET ROOM. A phone's microphone, with no gain control
// of its own, comes in far under the demo band. The room's floor is the
// input's level at its lowest (the master follows it: it falls at once and
// rises slowly); what the detector hears of the microphone is lifted until
// that floor is at -48 dBFS, by 30 dB at most, and an onset counts only if
// it stands out of the floor, by 4 to 11 dB with the sensitivity: lifted,
// the room's own noise would be heard as hits. The levels sent stay the
// input's own, and the demo band's parts are heard as before.
//
// A TAKE FROM THE MICROPHONE IS RAISED: its loop to where the demo band's
// takes of that layer peak (0 dBFS, the melody -9), by 40 dB at most, never
// down, and only if something in it stood out of the room (an empty take
// would be the room's hiss at the band's level). The layer is already
// looping when the take ends, so the take is not scaled where it plays: from
// the moment the layer is set, its strip raises the take by what its loudest
// so far asks for; once the take is complete, its loop's peak is measured
// on the server, the whole take is scaled into a spare buffer, which takes
// its place, and the strip, in the same block, raises it by what is left
// (nothing, unless the end of the take was its loudest: that rest then fades
// out over a second).
// The switch is not heard. The demo band's takes are not touched.
//
// THE FILLS. `slice` plays a piece of a layer's buffer (forwards, or
// backwards with a swelling envelope for the reverse swell), `riser` a
// noise sweep, `impact` the low boom and crash on a drop.
//
//   strip(l, buf, off, len)      layer l loops buf from off for len seconds
//   gain(l, x), pan(l, pan, width), hear(l, x)  (how loud the demo plays it)
//   jump(l, pos)                 to pos in the loop (l -1: all)
//   ramp(l, what, to, secs)      from where it is; what: 0 gain 1 low-pass
//                                2 high-pass 3 send 4 rate (l -1: all)
//   slice(l, pos, dur, rate, gain, pan, cut, send, swell)
//   riser(dur, gain), impact(gain), click(vel, accent)
//   drum(kind, vel)  1 kick 2 snare 3 clap 4 hat 5 open hat
//   bass(note, vel, dur), keys(n1, n2, n3, n4, vel, dur), lead(note, vel, dur)
//   rec(l, buf, src, secs, rate)  src 0 the input, 1 the demo band's part
//                                for layer l; rate: outline peaks per second
//   stoprec(l), mic(on), micgain(x), monitor(x), thresh(x)
//   keep(buf, path, secs), recall(buf, path)   (/charpente/loaded buf)
//   fx(name, x), space(x), level(x)
//
//   to the script (OSC, port 10111):
//   /charpente/onset l t peak low mid high   (t: seconds since rec start)
//   /charpente/peak l i peak                 (i from 1, one per 1/rate s)
//   /charpente/done l g                      (g: what a take from the
//                                            microphone was raised by, 1 if
//                                            not; sent once it is raised)
//   /charpente/lv l1 l2 l3 l4 input out
//   /charpente/loaded buf

Engine_Charpente : CroneEngine {
	classvar <nBufs = 8, <maxSecs = 27;
	// the peak a take from the microphone is raised to, per layer: where the
	// demo band's takes of it peak (rhythm, bass and chords about 1.33,
	// kept under full scale here; the melody 0.35); and by how much at most
	classvar <takeLevels = #[1.0, 1.0, 1.0, 0.35], <maxLift = 100;
	var bufs, sr, bus, fxBus, lvBus, demoBus, grpD, grpR, grpS, grpF, strips, master, recs, lua, osc,
		lBuf, lOff, hear, micGain = 1, thresh = 0.3,
		// the spare buffer and the room's floor; recBuf: the buffer each
		// layer records into. Per buffer: lift, what the strips raise it by
		// while it holds a take from the microphone not yet scaled (nil: not
		// decided yet); pend, such a take; sofar, its loudest so far; span,
		// the frames its loop plays; frames, how many it was recorded over;
		// gens, counts what was written into it
		spare, quietBus, recBuf, lift, pend, sofar, heard, span, frames, gens, baking = false;

	*new { arg context, doneCallback;
		^super.new(context, doneCallback);
	}

	*defs {
		// a demo instrument: to its layer's recorder, and heard as the
		// layer will sound
		var demoOut = { arg sig;
			Out.ar(\rec.ir(0), sig);
			Out.ar(\out.ir(0), (sig * \hear.ir(1)).dup);
		};
		^[
			// ------------------------------------------------------- a layer
			SynthDef(\charpente_strip, {
				var sr = SampleRate.ir;
				var buf = \buf.kr(0);
				var off = \off.kr(0) * sr;
				var len = (\len.kr(16) * sr).max(64);
				var jt = \t_jump.tr(0);
				var pos = (\pos.kr(0) * sr).clip(0, len - 1);
				var tog = ToggleFF.kr(jt);
				// each ramp starts from where the value is (the values fed back a
				// block later), whenever its command comes
				var fb = LocalIn.kr(5, [0, 19000, 20, 0.12, 1]);
				var lin = { arg cur, t, to, d;
					var from = Latch.kr(cur, t);
					from + ((to - from) * Sweep.kr(t, 1 / d.max(0.001)).min(1))
				};
				var ex = { arg cur, t, to, d;
					var from = Latch.kr(cur.max(1).log, t);
					(from + ((to.max(1).log - from) * Sweep.kr(t, 1 / d.max(0.001)).min(1))).exp
				};
				var rate = lin.(fb[4], \t_r.tr(0), \r1.kr(1), \rd.kr(0.01));
				var phA = Phasor.ar(jt * tog, rate, off, off + len, off + pos);
				var phB = Phasor.ar(jt * (1 - tog), rate, off, off + len, off + pos);
				var xf = Lag.ar(K2A.ar(tog), 0.006);
				var g = lin.(fb[0], \t_g.tr(0), \g1.kr(0), \gd.kr(0.02));
				var cut = ex.(fb[1], \t_c.tr(0), \c1.kr(19000), \cd.kr(0.02));
				var hp = ex.(fb[2], \t_h.tr(0), \h1.kr(20), \hd.kr(0.02));
				var snd = lin.(fb[3], \t_s.tr(0), \s1.kr(0.12), \sd.kr(0.02));
				// a take from the microphone not yet scaled in its buffer is
				// raised here: from k0 to k1 in kd seconds, both given by the
				// command (not from where it is), so that the buffer and the
				// raise change in the same block
				var k0 = \k0.kr(1);
				var k = k0 + ((\k1.kr(1) - k0) * Sweep.kr(\t_k.tr(0), 1 / \kd.kr(0.001).max(0.001)).min(1));
				var sig, side, out;
				LocalOut.kr([g, cut, hp, snd, rate]);
				cut = cut.clip(30, 19500);
				hp = hp.clip(20, 5000);
				sig = (BufRd.ar(1, buf, phA, 0, 4) * xf) + (BufRd.ar(1, buf, phB, 0, 4) * (1 - xf));
				sig = RLPF.ar(LPF.ar(sig, cut), cut, 0.75);
				sig = HPF.ar(sig, hp);
				sig = sig * g * k * \level.kr(0).lag(0.08);
				// width: a delayed copy on the side only (the mono sum stays clean)
				side = HPF.ar(DelayC.ar(sig, 0.03, 0.0137), 250) * \wide.kr(0).lag(0.1);
				out = Pan2.ar(sig, \pan.kr(0).lag(0.1)) + [side, side.neg];
				Out.ar(\out.ir(0), out);
				Out.ar(\fx.ir(0), out * snd);
				Out.kr(\lv.ir(0), A2K.kr(Amplitude.ar(sig, 0.005, 0.12)));
			}),

			// ------------------------------------------------------ the tape
			SynthDef(\charpente_rec, {
				var useMic = \mic.ir(0);
				var mic = SoundIn.ar(0) * \micgain.ir(1) * useMic;
				var demo = In.ar(\demo.ir(0));
				var in = mic + demo;
				var secs = \secs.ir(16), lid = \layer.ir(0), th = \thresh.ir(0.3);
				var t = Sweep.kr(0, 1);
				// (Amplitude.kr on an audio input runs its times 64 times too fast)
				var tot = A2K.kr(Amplitude.ar(in, 0.001, 0.03));
				// the ear (see the header): the microphone lifted over the room's
				// floor, and an onset kept only if it stands out of it (always,
				// for the demo band: its parts reach the detector as they are)
				var quiet = In.kr(\quiet.ir(0)).max(1e-6);
				var lift = (0.004 / quiet).clip(1, 31.6).lag(0.5);
				var chain = FFT(LocalBuf(512), (mic * lift) + demo, 0.5, 1);
				var on = Trig1.kr(Onsets.kr(chain, th, \rcomplex, 0.6, 0.08, 6, 11), 0.035);
				var atk = Peak.kr(tot, on);
				var stands = (atk > (Latch.kr(quiet, on) * (th * 6).clip(1.6, 3.6))).max(1 - useMic);
				var low = A2K.kr(Amplitude.ar(LPF.ar(LPF.ar(in, 160), 160), 0.001, 0.03));
				var mid = A2K.kr(Amplitude.ar(BPF.ar(in, 1800, 1.2), 0.001, 0.03));
				var high = A2K.kr(Amplitude.ar(HPF.ar(HPF.ar(in, 6000), 6000), 0.001, 0.03));
				var d = TDelay.kr(on, 0.025);
				var tick = Impulse.kr(\prate.ir(8));
				var pk = Peak.kr(in.abs, Delay1.kr(tick));
				RecordBuf.ar(in, \buf.ir(0), 0, 1, 0, 1, 0);
				SendReply.kr(d * stands, '/charpente/onset', [lid, Latch.kr(t, on),
					atk, Peak.kr(low, on), Peak.kr(mid, on), Peak.kr(high, on)]);
				SendReply.kr(tick, '/charpente/peak', [lid, PulseCount.kr(tick), pk]);
				SendReply.kr(TDelay.kr(Impulse.kr(0), secs), '/charpente/done', [lid]);
				Line.kr(0, 0, secs + 0.05, doneAction: 2);
			}),

			// the loudest sample of n frames from `from` (a multiple of 64): 64
			// frames read each sample, the loop of a take of 16 s in a quarter
			// of a second
			SynthDef(\charpente_peak, {
				var b = \buf.ir(0), steps = (\n.ir(64) / 64).ceil.max(1);
				var dur = (steps + 1) / SampleRate.ir;
				// (from -1: the first frames are read whether the line starts on
				// its first value or its second)
				var k = (Line.ar(-1, steps, dur).floor.clip(0, steps - 1) * 64) + \from.ir(0);
				var m = Array.fill(64, { arg j; BufRd.ar(1, b, k + j, 0, 1).abs }).reduce(\max);
				var done = TDelay.kr(Impulse.kr(0), dur + 0.005);
				SendReply.kr(done, '/charpente/takepeak', [\id.ir(0), A2K.kr(Peak.ar(m))]);
				FreeSelf.kr(TDelay.kr(done, 0.01));
			}),

			// ----------------------------------------------------- the fills
			// a piece of a layer; backwards, it starts at its end
			SynthDef(\charpente_slice, {
				var sr = SampleRate.ir, b = \buf.ir(0), dur = \dur.ir(0.1).max(0.005), rate = \rate.ir(1);
				var start = (\pos.ir(0) + ((rate < 0) * dur * rate.abs)) * sr;
				var sig = PlayBuf.ar(1, b, rate * BufRateScale.ir(b), 1, start, 0);
				var rA = (dur * 0.3).min(0.012);
				var envA = EnvGen.ar(Env([0, 1, 1, 0], [0.0015, (dur - 0.0015 - rA).max(0), rA], [0, 0, -3]));
				var envB = EnvGen.ar(Env([0, 1, 0], [dur * 0.9, dur * 0.1], [4, -3]));
				var env = Select.ar(\swell.ir(0), [envA, envB]);
				sig = LPF.ar(sig, \cut.ir(18000).clip(100, 19000)) * env * \gain.ir(0.8);
				sig = Pan2.ar(sig, \pan.ir(0));
				Out.ar(\out.ir(0), sig);
				Out.ar(\fx.ir(0), sig * \send.ir(0));
				Line.kr(0, 0, dur + 0.02, doneAction: 2);
			}),
			// filtered noise climbing to the drop, a faint saw under it
			SynthDef(\charpente_riser, {
				var dur = \dur.ir(4).max(0.1), gain = \gain.ir(0.5);
				var ph = Line.kr(0, 1, dur, doneAction: 2);
				var f = 250 * (40 ** ph);
				var nz = [WhiteNoise.ar, WhiteNoise.ar];
				var band = BPF.ar(nz, f, 0.9 - (0.7 * ph)) * (1.5 + ph);
				var air = HPF.ar(nz, (f * 0.8).min(16000)) * 0.12;
				var tone = VarSaw.ar(f * [0.125, 0.1257], 0, 0.3) * 0.05 * ph;
				var tail = 1 - ((ph - 0.994) / 0.006).clip(0, 1);
				var sig = (band + air + tone) * ph.squared * gain * tail;
				Out.ar(\out.ir(0), sig);
				Out.ar(\fx.ir(0), sig * 0.6);
			}),
			// the drop's first beat: a falling sub, a thump and a crash
			SynthDef(\charpente_impact, {
				var gain = \gain.ir(0.6);
				var f = EnvGen.kr(Env([110, 48, 38], [0.06, 1.0], \exp));
				var sub = SinOsc.ar(f, 0.5pi) * EnvGen.ar(Env([0, 1, 0], [0.003, 1.5], [0, -4]));
				var thump = LPF.ar(WhiteNoise.ar, 1800) * EnvGen.ar(Env.perc(0.001, 0.06)) * 0.5;
				var metal = Mix(Pulse.ar([317, 422, 563, 711, 1013, 1457] * 2.1, 0.5)) * 0.08;
				var cr = HPF.ar(BPF.ar(metal, 7500, 1.2) + (WhiteNoise.ar * 0.3), 3500);
				var crash = [cr, DelayN.ar(cr, 0.02, 0.009)] * EnvGen.ar(Env([0, 1, 0], [0.002, 2.2], [0, -5]));
				var sig = (((sub * 0.8) + thump).dup + (crash * 0.35)) * gain;
				Out.ar(\out.ir(0), sig);
				Out.ar(\fx.ir(0), sig * 0.4);
				Line.kr(0, 0, 2.4, doneAction: 2);
			}),
			// the count-in: a woodblock
			SynthDef(\charpente_click, {
				var v = \vel.ir(0.8), f = \f.ir(1800);
				var sig = Ringz.ar(Impulse.ar(0), [f, f * 2.03], [0.04, 0.02]).sum * 0.3;
				sig = sig + (HPF.ar(WhiteNoise.ar, 3000) * EnvGen.ar(Env.perc(0.0005, 0.004)) * 0.2);
				Out.ar(\out.ir(0), (sig * v).dup);
				Line.kr(0, 0, 0.12, doneAction: 2);
			}),

			// ------------------------------------------------- the demo band
			SynthDef(\charpente_kick, {
				var v = \vel.ir(0.9);
				var f = 52 * EnvGen.kr(Env([3.2, 1.35, 1], [0.025, 0.12], [-4, -2]));
				var body = SinOsc.ar(f, 0.5pi) * EnvGen.ar(Env([0, 1, 0.6, 0], [0.002, 0.09, 0.32], [0, -2, -4]));
				var click = HPF.ar(WhiteNoise.ar, 1500) * EnvGen.ar(Env.perc(0.0005, 0.006)) * 0.3;
				demoOut.((((body * 1.4).tanh * 0.75) + click) * v * 0.8);
				Line.kr(0, 0, 0.5, doneAction: 2);
			}),
			SynthDef(\charpente_snare, {
				var v = \vel.ir(0.9), nz = WhiteNoise.ar;
				var tone = ((SinOsc.ar(EnvGen.kr(Env([260, 185], [0.03]))) * 0.6) + (SinOsc.ar(330) * 0.25))
					* EnvGen.ar(Env.perc(0.001, 0.11, 1, -5));
				var wires = ((BPF.ar(nz, 4800, 1.1) * 1.1) + (HPF.ar(nz, 7500) * 0.4)) * EnvGen.ar(Env.perc(0.001, 0.2, 1, -4));
				var snap = BPF.ar(nz, 1900, 0.8) * EnvGen.ar(Env.perc(0.0005, 0.02)) * 0.8;
				demoOut.((tone + wires + snap) * v * 0.55);
				Line.kr(0, 0, 0.35, doneAction: 2);
			}),
			SynthDef(\charpente_clap, {
				var v = \vel.ir(0.8);
				var nz = BPF.ar(WhiteNoise.ar, 1250, 0.9);
				var e1 = EnvGen.ar(Env.perc(0.0005, 0.010, 1, -4));
				var e2 = DelayN.ar(e1, 0.03, 0.011), e3 = DelayN.ar(e1, 0.03, 0.022);
				var tail = EnvGen.ar(Env([0, 0, 1, 0], [0.024, 0.001, 0.16], -5));
				var sig = (nz * (e1 + (e2 * 0.85) + (e3 * 0.75))) + (nz * tail * 0.6);
				demoOut.(HPF.ar(sig, 500) * v * 1.4);
				Line.kr(0, 0, 0.3, doneAction: 2);
			}),
			// six square waves (the 808's metal) through the highs
			SynthDef(\charpente_hat, {
				var v = \vel.ir(0.6), dec = \dec.ir(0.05);
				var sq = Mix(Pulse.ar([205.3, 304.4, 369.6, 522.7, 540, 800] * 1.62, 0.5)) * 0.18;
				var metal = HPF.ar(BPF.ar(sq, 9800, 0.9), 7000);
				var nz = HPF.ar(WhiteNoise.ar, 8000) * 0.25;
				var env = EnvGen.ar(Env.perc(0.0008, dec, 1, -6));
				demoOut.((metal + nz) * env * v * 0.6);
				Line.kr(0, 0, dec + 0.05, doneAction: 2);
			}),
			SynthDef(\charpente_bass, {
				var f = \freq.ir(73.4), v = \vel.ir(0.8), dur = \dur.ir(0.2);
				var env = EnvGen.ar(Env([0, 1, 0.75, 0], [0.004, dur, 0.05], [0, -1, -4]), doneAction: 2);
				var fenv = EnvGen.kr(Env([0, 1, 0.25], [0.003, 0.18], -4));
				var osc = (Saw.ar(f * [1, 1.004]).sum * 0.3) + (Pulse.ar(f, 0.5) * 0.25) + (SinOsc.ar(f) * 0.5);
				var sig = RLPF.ar(osc, (180 + (fenv * 1400 * v)).clip(40, 8000), 0.55);
				sig = (sig * 1.6).tanh * 0.7;
				demoOut.(sig * env * v * 0.6);
			}),
			// an electric piano: four phase-modulated voices, the bark of the
			// tine at the attack
			SynthDef(\charpente_keys, {
				var v = \vel.ir(0.7), dur = \dur.ir(0.5);
				var fs = [\n1.ir(60), \n2.ir(64), \n3.ir(67), \n4.ir(71)].midicps;
				var idx = EnvGen.kr(Env([(2.2 * v) + 0.3, 0.35], [0.9], -4));
				var bark = EnvGen.kr(Env.perc(0.001, 0.25)) * 0.12 * v;
				var env = EnvGen.ar(Env([0, 1, 0.4, 0], [0.003, dur, 0.35], [0, -3, -4]), doneAction: 2);
				var sig = Mix.fill(4, { arg i;
					var f = fs[i] * (1 + ((i - 1.5) * 0.0006));
					SinOsc.ar(f, SinOsc.ar(f) * idx) + (SinOsc.ar(f * 4) * bark)
				});
				sig = LPF.ar(sig, 6000) * (1 + (SinOsc.kr(4.5) * 0.06));
				demoOut.(sig * env * v * 0.16);
			}),
			SynthDef(\charpente_lead, {
				var f = \freq.ir(440), v = \vel.ir(0.7), dur = \dur.ir(0.3);
				var vib = 1 + (SinOsc.kr(5.2) * 0.004 * EnvGen.kr(Env([0, 0, 1], [0.18, 0.3])));
				var env = EnvGen.ar(Env([0, 1, 0.7, 0], [0.006, dur, 0.12], [0, -2, -3]), doneAction: 2);
				var osc = (Saw.ar(f * vib * [0.997, 1.003]).sum * 0.4) + (Pulse.ar(f * vib * 0.5, 0.3) * 0.2);
				var fe = EnvGen.kr(Env([0, 1, 0.35], [0.005, 0.35], -3));
				var sig = RLPF.ar(osc, ((900 + (fe * 3800)) * (0.8 + (v * 0.4))).clip(100, 12000), 0.5);
				sig = LPF.ar(sig, 7000);
				demoOut.(sig * env * v * 0.45);
			}),

			// ------------------------------------------------------ the master
			SynthDef(\charpente_master, {
				var sig = In.ar(\in.ir(0), 2);
				var fx = HPF.ar(In.ar(\fxin.ir(0), 2), 180);
				var verb = FreeVerb2.ar(fx[0], fx[1], 1, \room.kr(0.7).clip(0, 1), \damp.kr(0.45).clip(0, 1));
				var inp = SoundIn.ar(0) * \micgain.kr(1).lag(0.1) * \mic.kr(0).lag(0.05);
				var comp = \comp.kr(0.3).lag(0.1).clip(0, 1);
				var thresh, slope, makeup, lv;
				sig = sig + (verb * \space.kr(1).lag(0.1)) + (inp * \monitor.kr(0).lag(0.05)).dup;
				sig = BLowShelf.ar(sig, 110, 1, \bass.kr(0).lag(0.1).clip(-15, 15));
				sig = BHiShelf.ar(sig, 6000, 1, \treble.kr(0).lag(0.1).clip(-15, 15));
				thresh = (-24 * comp).dbamp;
				slope = 1 / (1 + (3 * comp));
				makeup = thresh.pow((slope - 1) * 0.5);
				sig = Compander.ar(sig, sig[0].abs.max(sig[1].abs), thresh, 1, slope, 0.008, 0.15) * makeup;
				// the trim, measured with the demo band's piece: the drops at RMS 0.10-0.13
				sig = Limiter.ar(LeakDC.ar(sig) * \level.kr(1).lag(0.1) * 0.48, 0.95, 0.01);
				lv = In.kr(\lv.ir(0), 4);
				SendReply.kr(Impulse.kr(15), '/charpente/lv', lv ++ [A2K.kr(Amplitude.ar(inp, 0.003, 0.12)),
					A2K.kr(Amplitude.ar((sig[0] + sig[1]) * 0.5, 0.003, 0.12))]);
				// the room's floor, for the tape's ear: the input's level at its
				// lowest, followed here all along so that a take starts with it
				Out.kr(\quiet.ir(0), LagUD.kr(A2K.kr(Amplitude.ar(inp, 0.001, 0.03)), 6, 0.15));
				Out.ar(\out.ir(0), sig);
			})
		]
	}

	alloc {
		var s = context.server;
		var paths = ['/charpente/lv'];
		Engine_Charpente.defs.do(_.add);
		sr = s.sampleRate ? 48000;
		bufs = Array.fill(nBufs, { Buffer.alloc(s, (maxSecs * sr).asInteger, 1) });
		// where a take from the microphone is scaled before it takes its
		// buffer's place (the buffer it leaves is the next spare)
		spare = Buffer.alloc(s, (maxSecs * sr).asInteger, 1);
		s.sync;
		bus = Bus.audio(s, 2);
		fxBus = Bus.audio(s, 2);
		lvBus = Bus.control(s, 4);
		quietBus = Bus.control(s, 1);
		demoBus = Array.fill(4, { Bus.audio(s, 1) });
		lBuf = [0, 1, 2, 3];
		lOff = [0, 0, 0, 0];
		hear = [1, 1, 1, 1];
		recs = [nil, nil, nil, nil];
		recBuf = [0, 0, 0, 0];
		lift = Array.fill(nBufs, 1);
		pend = Array.fill(nBufs, false);
		sofar = Array.fill(nBufs, 0);
		heard = Array.fill(nBufs, 0);
		span = Array.newClear(nBufs);
		frames = Array.fill(nBufs, 0);
		gens = Array.fill(nBufs, 0);
		grpD = Group.head(context.xg);
		grpR = Group.after(grpD);
		grpS = Group.after(grpR);
		grpF = Group.after(grpS);
		strips = Array.fill(4, { arg i;
			Synth.tail(grpS, \charpente_strip, [\buf, bufs[i], \out, bus, \fx, fxBus, \lv, lvBus.index + i, \level, 0])
		});
		master = Synth.tail(context.xg, \charpente_master, [\in, bus, \fxin, fxBus, \lv, lvBus.index,
			\quiet, quietBus.index, \out, context.out_b]);
		lua = NetAddr("127.0.0.1", 10111);
		osc = paths.collect({ arg p; OSCFunc({ arg msg; lua.sendMsg(p, *msg[3..]) }, p) }) ++ [
			// a take's onsets, to the script, and counted here: a take in which
			// nothing stood out of the room is not raised (it would only be the
			// room's hiss brought up to the band's level)
			OSCFunc({ arg msg;
				var l = msg[3].asInteger.clip(0, 3);
				if (recs[l].notNil and: { recs[l].nodeID == msg[1] }) {
					heard[recBuf[l]] = heard[recBuf[l]] + 1;
				};
				lua.sendMsg('/charpente/onset', *msg[3..]);
			}, '/charpente/onset'),
			// a take's peaks, to the script, and kept here: its loudest so far
			OSCFunc({ arg msg;
				var l = msg[3].asInteger.clip(0, 3);
				if (recs[l].notNil and: { recs[l].nodeID == msg[1] }) {
					sofar[recBuf[l]] = sofar[recBuf[l]].max(msg[5]);
				};
				lua.sendMsg('/charpente/peak', *msg[3..]);
			}, '/charpente/peak'),
			// a take is complete: one from the microphone is raised first
			OSCFunc({ arg msg;
				var l = msg[3].asInteger.clip(0, 3);
				var b = recBuf[l], mine;
				mine = recs[l].notNil and: { recs[l].nodeID == msg[1] };
				if (mine) { recs[l] = nil };
				if (mine and: { pend[b] }) {
					Routine.run({ this.raise(l, b) }, clock: SystemClock);
				} {
					lua.sendMsg('/charpente/done', l, 1);
				};
			}, '/charpente/done')
		];

		this.addCommand("strip", "iiff", { arg msg;
			var l = msg[1].asInteger.clip(0, 3), b = msg[2].asInteger.clip(0, nBufs - 1);
			var len = msg[4].clip(0.05, maxSecs), k;
			lBuf[l] = b;
			lOff[l] = msg[3].clip(0, maxSecs);
			// a take from the microphone not yet scaled: raised here by what its
			// loudest so far asks for (decided once), and its loop's frames
			// kept for its peak
			if (pend[b]) {
				if (lift[b].isNil and: { heard[b] > 0 }) { lift[b] = this.gainFor(sofar[b], l) };
				span[b] = [(lOff[l] * sr / 64).floor.asInteger * 64, ((lOff[l] + len) * sr / 64).ceil.asInteger * 64];
			};
			k = lift[b] ? 1;
			strips[l].set(\buf, bufs[b], \off, lOff[l], \len, len, \t_k, 1, \k0, k, \k1, k);
		});
		this.addCommand("gain", "if", { arg msg; strips[msg[1].asInteger.clip(0, 3)].set(\level, msg[2].clip(0, 4)) });
		this.addCommand("pan", "iff", { arg msg;
			strips[msg[1].asInteger.clip(0, 3)].set(\pan, msg[2].clip(-1, 1), \wide, msg[3].clip(0, 1.5));
		});
		this.addCommand("hear", "if", { arg msg; hear[msg[1].asInteger.clip(0, 3)] = msg[2].clip(0, 4) });
		this.addCommand("jump", "if", { arg msg;
			var l = msg[1].asInteger, p = msg[2].max(0);
			if (l < 0) { grpS.set(\pos, p, \t_jump, 1) } { strips[l.clip(0, 3)].set(\pos, p, \t_jump, 1) };
		});
		this.addCommand("ramp", "iiff", { arg msg;
			var l = msg[1].asInteger, w = msg[2].asInteger.clip(0, 4);
			var k = [[\g1, \gd, \t_g], [\c1, \cd, \t_c], [\h1, \hd, \t_h], [\s1, \sd, \t_s], [\r1, \rd, \t_r]][w];
			var b = msg[3], d = msg[4].clip(0.001, 120);
			b = ((w == 1) or: { w == 2 }).if({ b.clip(20, 20000) }, { b.clip(0, 4) });
			if (l < 0) { grpS.set(k[0], b, k[1], d, k[2], 1) } { strips[l.clip(0, 3)].set(k[0], b, k[1], d, k[2], 1) };
		});
		this.addCommand("slice", "ifffffffi", { arg msg;
			var l = msg[1].asInteger.clip(0, 3);
			Synth.tail(grpF, \charpente_slice, [\buf, bufs[lBuf[l]], \pos, lOff[l] + msg[2].max(0), \dur, msg[3].clip(0.005, 4),
				\rate, msg[4].clip(-4, 4), \gain, msg[5].clip(0, 4) * (lift[lBuf[l]] ? 1), \pan, msg[6].clip(-1, 1), \cut, msg[7].clip(100, 20000),
				\send, msg[8].clip(0, 1), \swell, msg[9].asInteger.clip(0, 1), \out, bus, \fx, fxBus]);
		});
		this.addCommand("riser", "ff", { arg msg;
			Synth.tail(grpF, \charpente_riser, [\dur, msg[1].clip(0.1, 60), \gain, msg[2].clip(0, 2), \out, bus, \fx, fxBus]);
		});
		this.addCommand("impact", "f", { arg msg;
			Synth.tail(grpF, \charpente_impact, [\gain, msg[1].clip(0, 2), \out, bus, \fx, fxBus]);
		});
		this.addCommand("click", "fi", { arg msg;
			Synth.tail(grpF, \charpente_click, [\vel, msg[1].clip(0, 1.5), \f, (msg[2] > 0).if(2400, 1700), \out, bus]);
		});

		this.addCommand("drum", "if", { arg msg;
			var k = msg[1].asInteger.clip(1, 5), v = msg[2].clip(0, 1.5);
			var def = [\charpente_kick, \charpente_snare, \charpente_clap, \charpente_hat, \charpente_hat][k - 1];
			Synth.tail(grpD, def, [\vel, v, \dec, (k == 5).if(0.38, 0.05), \rec, demoBus[0], \out, bus, \hear, hear[0]]);
		});
		this.addCommand("bass", "fff", { arg msg;
			Synth.tail(grpD, \charpente_bass, [\freq, msg[1].clip(12, 100).midicps, \vel, msg[2].clip(0, 1.5),
				\dur, msg[3].clip(0.02, 8), \rec, demoBus[1], \out, bus, \hear, hear[1]]);
		});
		this.addCommand("keys", "iiiiff", { arg msg;
			Synth.tail(grpD, \charpente_keys, [\n1, msg[1].clip(20, 110), \n2, msg[2].clip(20, 110), \n3, msg[3].clip(20, 110),
				\n4, msg[4].clip(20, 110), \vel, msg[5].clip(0, 1.5), \dur, msg[6].clip(0.02, 8),
				\rec, demoBus[2], \out, bus, \hear, hear[2]]);
		});
		this.addCommand("lead", "fff", { arg msg;
			Synth.tail(grpD, \charpente_lead, [\freq, msg[1].clip(20, 110).midicps, \vel, msg[2].clip(0, 1.5),
				\dur, msg[3].clip(0.02, 8), \rec, demoBus[3], \out, bus, \hear, hear[3]]);
		});

		this.addCommand("rec", "iiiff", { arg msg;
			var l = msg[1].asInteger.clip(0, 3), b = msg[2].asInteger.clip(0, nBufs - 1);
			var src = msg[3].asInteger, secs = msg[4].clip(0.1, maxSecs);
			// what the buffer held is forgotten; a take from the microphone
			// waits for its raise
			gens[b] = gens[b] + 1;
			pend[b] = (src == 0);
			lift[b] = (src == 0).if(nil, 1);
			sofar[b] = 0;
			heard[b] = 0;
			span[b] = nil;
			frames[b] = ((secs * sr).min(bufs[b].numFrames) / 64).floor.asInteger * 64;
			recBuf[l] = b;
			recs[l] = Synth.tail(grpR, \charpente_rec, [\buf, bufs[b], \layer, l, \mic, (src == 0).if(1, 0),
				\micgain, micGain, \demo, demoBus[l], \secs, secs, \prate, msg[5].clip(0.5, 64), \thresh, thresh,
				\quiet, quietBus.index]);
		});
		this.addCommand("stoprec", "i", { arg msg;
			var l = msg[1].asInteger.clip(0, 3);
			var b = recBuf[l];
			if (recs[l].notNil) {
				recs[l].free;
				recs[l] = nil;
				// a cancelled take is not raised
				gens[b] = gens[b] + 1;
				pend[b] = false;
				lift[b] = 1;
			};
		});
		this.addCommand("mic", "i", { arg msg; master.set(\mic, msg[1].clip(0, 1)) });
		this.addCommand("micgain", "f", { arg msg; micGain = msg[1].clip(0, 16); master.set(\micgain, micGain) });
		this.addCommand("monitor", "f", { arg msg; master.set(\monitor, msg[1].clip(0, 2)) });
		this.addCommand("thresh", "f", { arg msg; thresh = msg[1].clip(0.01, 2) });

		this.addCommand("keep", "isf", { arg msg;
			var b = msg[1].asInteger.clip(0, nBufs - 1), path = msg[2].asString;
			var n = (msg[3].clip(0.1, maxSecs) * sr).asInteger;
			var write = { if (bufs.notNil) { bufs[b].write(path, "wav", "int16", n) } };
			// a take from the microphone is kept once it is raised
			if (pend[b]) {
				Routine.run({
					var t0 = Main.elapsedTime;
					while { pend.notNil and: { pend[b] } and: { Main.elapsedTime - t0 < 3 } } { 0.05.wait };
					write.value;
				}, clock: SystemClock);
			} {
				write.value;
			};
		});
		this.addCommand("recall", "is", { arg msg;
			var b = msg[1].asInteger.clip(0, nBufs - 1), path = msg[2].asString;
			gens[b] = gens[b] + 1;
			pend[b] = false;
			lift[b] = 1;
			Routine.run({
				bufs[b].fill(0, bufs[b].numFrames, 0);
				bufs[b].read(path, 0, bufs[b].numFrames, 0);
				context.server.sync;
				lua.sendMsg('/charpente/loaded', b);
			}, clock: SystemClock);
		});

		this.addCommand("fx", "sf", { arg msg;
			var k = msg[1].asSymbol;
			if ([\room, \damp, \bass, \treble, \comp].includes(k)) { master.set(k, msg[2]) };
		});
		this.addCommand("space", "f", { arg msg; master.set(\space, msg[1].clip(0, 2)) });
		this.addCommand("level", "f", { arg msg; master.set(\level, msg[1].clip(0, 2)) });
	}

	// what a take of layer l with this peak is raised by: to its layer's
	// level, by maxLift at most, never down (nor by less than half a dB)
	gainFor { arg peak, l;
		var g = 1;
		if (peak.notNil and: { peak > 1e-6 }) {
			g = (takeLevels[l.clip(0, 3)] / peak).clip(1, maxLift);
			if (g < 1.06) { g = 1 };
		};
		^g
	}

	// the loudest sample of n frames of buf from `from`, measured on the
	// server (nil if it did not answer). Called from a Routine.
	peakOf { arg buf, from, n;
		var id = UniqueID.next, peak, t0 = Main.elapsedTime, f;
		if (n < 64) { ^0 };
		f = OSCFunc({ arg msg; if (msg[3].asInteger == id) { peak = msg[4] } }, '/charpente/takepeak');
		Synth.tail(grpR, \charpente_peak, [\buf, buf, \from, from, \n, n, \id, id]);
		while { peak.isNil and: { Main.elapsedTime - t0 < 3 } } { 0.01.wait };
		f.free;
		^peak
	}

	// a take from the microphone, complete, raised (see the header): its
	// loop's peak gives the gain, the whole take (its frames before and after
	// the loop too) is scaled by it into the spare buffer, which then takes
	// the take's place; the strips that play it get it in the same message
	// as the raise that keeps them where they were. Called from a Routine.
	raise { arg l, b;
		var gen = gens[b], n = frames[b], t0 = Main.elapsedTime;
		var a = 0, z = n, p, q0, q1, g, r, old;
		while { baking and: { Main.elapsedTime - t0 < 5 } } { 0.02.wait };
		baking = true;
		// (the tape runs on 50 ms after its done)
		0.06.wait;
		if (bufs.isNil) { ^nil };
		if (span[b].notNil) {
			a = span[b][0].clip(0, n);
			z = span[b][1].clip(a, n);
		};
		p = this.peakOf(bufs[b], a, z - a);
		q0 = this.peakOf(bufs[b], 0, a);
		q1 = this.peakOf(bufs[b], z, n - z);
		if (bufs.isNil) { ^nil };
		if (p.notNil and: { q0.notNil } and: { q1.notNil }) { g = (heard[b] > 0).if({ this.gainFor(p, l) }, 1) };
		if (g.notNil and: { g > 1 } and: { gens[b] == gen }) {
			spare.zero;
			bufs[b].copyData(spare, 0, 0, n);
			// (normalize brings the whole take's peak to a value: that peak
			// times g, so that every sample is scaled by g)
			spare.normalize(p.max(q0).max(q1) * g);
			context.server.sync;
		};
		if (bufs.isNil) { ^nil };
		if (gens[b] != gen) {
			// (the buffer was written again meanwhile: nothing was raised)
			g = 1;
		} {
			if (g.isNil) {
				// (no answer from the server: the take stays raised by the
				// strips, unscaled)
				g = lift[b] ? 1;
			} {
				// what the strips raise it by from now: what they did over g,
				// then nothing over a second, if that was not nothing already
				r = (lift[b] ? 1) / g;
				if ((r - 1).abs < 0.01) { r = 1 };
				if (g > 1) { old = bufs[b]; bufs[b] = spare; spare = old };
				4.do({ arg j;
					if (lBuf[j] == b) { strips[j].set(\buf, bufs[b], \t_k, 1, \k0, r, \k1, 1, \kd, 1) };
				});
				lift[b] = 1;
			};
			pend[b] = false;
		};
		baking = false;
		lua.sendMsg('/charpente/done', l, g);
	}

	free {
		if (osc.notNil) { osc.do(_.free); osc = nil };
		if (master.notNil) { master.free; master = nil };
		[grpF, grpS, grpR, grpD].do({ arg g; if (g.notNil) { g.free } });
		grpF = nil; grpS = nil; grpR = nil; grpD = nil;
		[bus, fxBus, lvBus, quietBus].do({ arg b; if (b.notNil) { b.free } });
		if (demoBus.notNil) { demoBus.do(_.free); demoBus = nil };
		if (bufs.notNil) { bufs.do({ arg b; if (b.notNil) { b.free } }); bufs = nil };
		if (spare.notNil) { spare.free; spare = nil };
	}
}
