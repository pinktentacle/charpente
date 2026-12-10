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
//   /charpente/done l
//   /charpente/lv l1 l2 l3 l4 input out
//   /charpente/loaded buf

Engine_Charpente : CroneEngine {
	classvar <nBufs = 8, <maxSecs = 27;
	var bufs, sr, bus, fxBus, lvBus, demoBus, grpD, grpR, grpS, grpF, strips, master, recs, lua, osc,
		lBuf, lOff, hear, micGain = 1, thresh = 0.3;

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
				var sig, side, out;
				LocalOut.kr([g, cut, hp, snd, rate]);
				cut = cut.clip(30, 19500);
				hp = hp.clip(20, 5000);
				sig = (BufRd.ar(1, buf, phA, 0, 4) * xf) + (BufRd.ar(1, buf, phB, 0, 4) * (1 - xf));
				sig = RLPF.ar(LPF.ar(sig, cut), cut, 0.75);
				sig = HPF.ar(sig, hp);
				sig = sig * g * \level.kr(0).lag(0.08);
				// width: a delayed copy on the side only (the mono sum stays clean)
				side = HPF.ar(DelayC.ar(sig, 0.03, 0.0137), 250) * \wide.kr(0).lag(0.1);
				out = Pan2.ar(sig, \pan.kr(0).lag(0.1)) + [side, side.neg];
				Out.ar(\out.ir(0), out);
				Out.ar(\fx.ir(0), out * snd);
				Out.kr(\lv.ir(0), A2K.kr(Amplitude.ar(sig, 0.005, 0.12)));
			}),

			// ------------------------------------------------------ the tape
			SynthDef(\charpente_rec, {
				var mic = SoundIn.ar(0) * \micgain.ir(1) * \mic.ir(0);
				var in = mic + In.ar(\demo.ir(0));
				var secs = \secs.ir(16), lid = \layer.ir(0);
				var t = Sweep.kr(0, 1);
				var chain = FFT(LocalBuf(512), in, 0.5, 1);
				var on = Trig1.kr(Onsets.kr(chain, \thresh.ir(0.3), \rcomplex, 0.6, 0.08, 6, 11), 0.035);
				// (Amplitude.kr on an audio input runs its times 64 times too fast)
				var tot = A2K.kr(Amplitude.ar(in, 0.001, 0.03));
				var low = A2K.kr(Amplitude.ar(LPF.ar(LPF.ar(in, 160), 160), 0.001, 0.03));
				var mid = A2K.kr(Amplitude.ar(BPF.ar(in, 1800, 1.2), 0.001, 0.03));
				var high = A2K.kr(Amplitude.ar(HPF.ar(HPF.ar(in, 6000), 6000), 0.001, 0.03));
				var d = TDelay.kr(on, 0.025);
				var tick = Impulse.kr(\prate.ir(8));
				var pk = Peak.kr(in.abs, Delay1.kr(tick));
				RecordBuf.ar(in, \buf.ir(0), 0, 1, 0, 1, 0);
				SendReply.kr(d, '/charpente/onset', [lid, Latch.kr(t, on),
					Peak.kr(tot, on), Peak.kr(low, on), Peak.kr(mid, on), Peak.kr(high, on)]);
				SendReply.kr(tick, '/charpente/peak', [lid, PulseCount.kr(tick), pk]);
				SendReply.kr(TDelay.kr(Impulse.kr(0), secs), '/charpente/done', [lid]);
				Line.kr(0, 0, secs + 0.05, doneAction: 2);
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
				Out.ar(\out.ir(0), sig);
			})
		]
	}

	alloc {
		var s = context.server;
		var paths = ['/charpente/onset', '/charpente/peak', '/charpente/done', '/charpente/lv'];
		Engine_Charpente.defs.do(_.add);
		sr = s.sampleRate ? 48000;
		bufs = Array.fill(nBufs, { Buffer.alloc(s, (maxSecs * sr).asInteger, 1) });
		s.sync;
		bus = Bus.audio(s, 2);
		fxBus = Bus.audio(s, 2);
		lvBus = Bus.control(s, 4);
		demoBus = Array.fill(4, { Bus.audio(s, 1) });
		lBuf = [0, 1, 2, 3];
		lOff = [0, 0, 0, 0];
		hear = [1, 1, 1, 1];
		recs = [nil, nil, nil, nil];
		grpD = Group.head(context.xg);
		grpR = Group.after(grpD);
		grpS = Group.after(grpR);
		grpF = Group.after(grpS);
		strips = Array.fill(4, { arg i;
			Synth.tail(grpS, \charpente_strip, [\buf, bufs[i], \out, bus, \fx, fxBus, \lv, lvBus.index + i, \level, 0])
		});
		master = Synth.tail(context.xg, \charpente_master, [\in, bus, \fxin, fxBus, \lv, lvBus.index, \out, context.out_b]);
		lua = NetAddr("127.0.0.1", 10111);
		osc = paths.collect({ arg p; OSCFunc({ arg msg; lua.sendMsg(p, *msg[3..]) }, p) });

		this.addCommand("strip", "iiff", { arg msg;
			var l = msg[1].asInteger.clip(0, 3), b = msg[2].asInteger.clip(0, nBufs - 1);
			lBuf[l] = b;
			lOff[l] = msg[3].clip(0, maxSecs);
			strips[l].set(\buf, bufs[b], \off, lOff[l], \len, msg[4].clip(0.05, maxSecs));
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
				\rate, msg[4].clip(-4, 4), \gain, msg[5].clip(0, 4), \pan, msg[6].clip(-1, 1), \cut, msg[7].clip(100, 20000),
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
			recs[l] = Synth.tail(grpR, \charpente_rec, [\buf, bufs[b], \layer, l, \mic, (src == 0).if(1, 0),
				\micgain, micGain, \demo, demoBus[l], \secs, secs, \prate, msg[5].clip(0.5, 64), \thresh, thresh]);
		});
		this.addCommand("stoprec", "i", { arg msg;
			var l = msg[1].asInteger.clip(0, 3);
			if (recs[l].notNil) { recs[l].free; recs[l] = nil };
		});
		this.addCommand("mic", "i", { arg msg; master.set(\mic, msg[1].clip(0, 1)) });
		this.addCommand("micgain", "f", { arg msg; micGain = msg[1].clip(0, 16); master.set(\micgain, micGain) });
		this.addCommand("monitor", "f", { arg msg; master.set(\monitor, msg[1].clip(0, 2)) });
		this.addCommand("thresh", "f", { arg msg; thresh = msg[1].clip(0.01, 2) });

		this.addCommand("keep", "isf", { arg msg;
			var b = msg[1].asInteger.clip(0, nBufs - 1);
			bufs[b].write(msg[2].asString, "wav", "int16", (msg[3].clip(0.1, maxSecs) * sr).asInteger);
		});
		this.addCommand("recall", "is", { arg msg;
			var b = msg[1].asInteger.clip(0, nBufs - 1), path = msg[2].asString;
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

	free {
		if (osc.notNil) { osc.do(_.free); osc = nil };
		if (master.notNil) { master.free; master = nil };
		[grpF, grpS, grpR, grpD].do({ arg g; if (g.notNil) { g.free } });
		grpF = nil; grpS = nil; grpR = nil; grpD = nil;
		[bus, fxBus, lvBus].do({ arg b; if (b.notNil) { b.free } });
		if (demoBus.notNil) { demoBus.do(_.free); demoBus = nil };
		if (bufs.notNil) { bufs.do({ arg b; if (b.notNil) { b.free } }); bufs = nil };
	}
}
