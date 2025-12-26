// FireflyAudio LiveView hook
//
// Each device synthesizes audio locally using the Web Audio API.
// The server broadcasts note events; the client schedules and plays them.

function makeReverbImpulse(audioCtx, seconds = 2.2, decay = 3.0) {
  const rate = audioCtx.sampleRate
  const length = Math.floor(rate * seconds)
  const impulse = audioCtx.createBuffer(2, length, rate)

  for (let ch = 0; ch < 2; ch++) {
    const data = impulse.getChannelData(ch)
    for (let i = 0; i < length; i++) {
      const t = i / length
      // decaying noise burst
      data[i] = (Math.random() * 2 - 1) * Math.pow(1 - t, decay)
    }
  }

  return impulse
}

function makeNoiseBuffer(audioCtx, seconds = 0.2) {
  const rate = audioCtx.sampleRate
  const length = Math.floor(rate * seconds)
  const buffer = audioCtx.createBuffer(1, length, rate)
  const data = buffer.getChannelData(0)
  for (let i = 0; i < length; i++) data[i] = Math.random() * 2 - 1
  return buffer
}

export const FireflyAudio = {
  mounted() {
    this.audio = {
      ctx: null,
      master: null,
      filter: null,
      delay: null,
      delayFb: null,
      convolver: null,
      reverbSend: null,
      delaySend: null,
      noise: null,
      started: false,
      beatPulseAt: 0,
      clockOffsetMs: 0, // server_ms - local_ms
      rttMs: null,
      volume: 0.75,
      pointer: {active: false, x: 0, y: 0, filterHz: 2200, reverb: 0.22},
      queue: [], // sorted by startAt (audio time)
      schedulerTimer: null,
      lookaheadSec: 0.15,
    }

    const ensureAudio = async () => {
      if (this.audio.ctx) return

      const AudioContext = window.AudioContext || window.webkitAudioContext
      const ctx = new AudioContext()

      // master chain
      const master = ctx.createGain()
      master.gain.value = this.audio.volume
      master.connect(ctx.destination)

      const filter = ctx.createBiquadFilter()
      filter.type = "lowpass"
      filter.frequency.value = 2200

      const delay = ctx.createDelay(1.0)
      delay.delayTime.value = 0.22
      const delayFb = ctx.createGain()
      delayFb.gain.value = 0.28
      delay.connect(delayFb)
      delayFb.connect(delay)

      const convolver = ctx.createConvolver()
      convolver.buffer = makeReverbImpulse(ctx, 2.4, 3.5)

      const reverbSend = ctx.createGain()
      reverbSend.gain.value = 0.22

      const delaySend = ctx.createGain()
      delaySend.gain.value = 0.18

      // routing
      filter.connect(master) // dry
      filter.connect(reverbSend)
      reverbSend.connect(convolver)
      convolver.connect(master)

      filter.connect(delaySend)
      delaySend.connect(delay)
      delay.connect(master)

      this.audio.ctx = ctx
      this.audio.master = master
      this.audio.filter = filter
      this.audio.delay = delay
      this.audio.delayFb = delayFb
      this.audio.convolver = convolver
      this.audio.reverbSend = reverbSend
      this.audio.delaySend = delaySend
      this.audio.noise = makeNoiseBuffer(ctx, 0.25)
    }

    const resumeAudio = async () => {
      await ensureAudio()
      if (this.audio.ctx.state !== "running") await this.audio.ctx.resume()
      this.audio.started = true
    }

    // user gesture unlock
    this.onPointerDown = e => {
      resumeAudio()
      this.audio.pointer.active = true
      this.audio.pointer.x = e.clientX
      this.audio.pointer.y = e.clientY
    }
    this.el.addEventListener("pointerdown", this.onPointerDown, {passive: true})

    this.onPointerUp = () => {
      this.audio.pointer.active = false
    }
    this.el.addEventListener("pointerup", this.onPointerUp, {passive: true})

    this.onPointerMove = e => {
      if (!this.audio.pointer.active || !this.audio.filter) return
      const dx = e.clientX - this.audio.pointer.x
      const dy = e.clientY - this.audio.pointer.y

      // left/right: filter
      const filterHz = Math.max(350, Math.min(6000, this.audio.pointer.filterHz + dx * 6))
      this.audio.filter.frequency.setTargetAtTime(filterHz, this.audio.ctx.currentTime, 0.03)

      // up/down: reverb send
      const reverb = Math.max(0, Math.min(0.6, this.audio.pointer.reverb + (-dy) * 0.0006))
      this.audio.reverbSend.gain.setTargetAtTime(reverb, this.audio.ctx.currentTime, 0.05)
    }
    this.el.addEventListener("pointermove", this.onPointerMove, {passive: true})

    // local controls
    const vol = document.getElementById("firefly-volume")
    const readout = document.getElementById("volume-readout")
    if (vol) {
      vol.addEventListener("input", () => {
        const v = Number(vol.value || 0)
        this.audio.volume = v
        if (this.audio.master) this.audio.master.gain.setTargetAtTime(v, this.audio.ctx.currentTime, 0.02)
        if (readout) readout.textContent = v.toFixed(2)
      }, {passive: true})
      if (readout) readout.textContent = Number(vol.value).toFixed(2)
    }

    // time sync with the conductor clock (improves multi-device alignment)
    const syncOnce = () => {
      const t0 = Date.now()
      this.pushEvent("time_sync", {client_sent_ms: t0}, reply => {
        const t1 = Date.now()
        const serverMs = Number(reply?.server_ms)
        if (!Number.isFinite(serverMs)) return
        this.audio.rttMs = t1 - t0
        // classic NTP-ish midpoint estimate
        this.audio.clockOffsetMs = serverMs - (t0 + t1) / 2

        const off = document.getElementById("ff-sync-offset")
        const rtt = document.getElementById("ff-sync-rtt")
        if (off) off.textContent = Math.round(this.audio.clockOffsetMs).toString()
        if (rtt) rtt.textContent = Math.round(this.audio.rttMs).toString()
      })
    }

    syncOnce()
    this.syncInterval = setInterval(syncOnce, 5000)

    // server events
    this.handleEvent("swarm:beat", payload => {
      this.audio.beatPulseAt = performance.now()
      // apply global ambience controls (alpha controlled)
      if (this.audio.started && this.audio.filter && this.audio.reverbSend) {
        const hz = Number(payload?.global_filter_hz)
        const reverb = Number(payload?.global_reverb)
        if (Number.isFinite(hz)) {
          this.audio.pointer.filterHz = hz
          this.audio.filter.frequency.setTargetAtTime(hz, this.audio.ctx.currentTime, 0.05)
        }
        if (Number.isFinite(reverb)) {
          this.audio.pointer.reverb = reverb
          this.audio.reverbSend.gain.setTargetAtTime(reverb, this.audio.ctx.currentTime, 0.07)
        }
      }
      // subtle tempo pulse could be done via CSS var
      // this.el.style.setProperty("--beat", String(payload.beat))
    })

    this.handleEvent("swarm:note", evt => {
      if (!this.audio.started) return
      const ctx = this.audio.ctx

      const now = ctx.currentTime
      // schedule against conductor clock
      const localTargetMs = Number(evt.timestamp || Date.now()) - this.audio.clockOffsetMs
      const deltaMs = localTargetMs - Date.now()
      const startAt = Math.max(now + 0.010, now + deltaMs / 1000)

      const duration = Math.max(0.02, Number(evt.duration || 0.18))
      const velocity = Math.max(0.0, Math.min(1.0, Number(evt.velocity || 0.55)))
      this.enqueueNote({...evt, startAt, duration, velocity})
    })

    // scheduler loop (keeps audio stable even if events arrive in bursts)
    const startScheduler = () => {
      if (this.audio.schedulerTimer) return
      this.audio.schedulerTimer = setInterval(() => this.flushQueue(), 25)
    }
    startScheduler()
  },

  destroyed() {
    if (this.syncInterval) clearInterval(this.syncInterval)
    if (this.audio?.schedulerTimer) clearInterval(this.audio.schedulerTimer)

    if (this.onPointerDown) this.el.removeEventListener("pointerdown", this.onPointerDown)
    if (this.onPointerUp) this.el.removeEventListener("pointerup", this.onPointerUp)
    if (this.onPointerMove) this.el.removeEventListener("pointermove", this.onPointerMove)
  },

  enqueueNote(note) {
    // insert sorted by startAt
    const q = this.audio.queue
    let i = q.length
    while (i > 0 && q[i - 1].startAt > note.startAt) i--
    q.splice(i, 0, note)
  },

  flushQueue() {
    if (!this.audio.started || !this.audio.ctx) return
    const ctx = this.audio.ctx
    const horizon = ctx.currentTime + this.audio.lookaheadSec

    while (this.audio.queue.length > 0 && this.audio.queue[0].startAt <= horizon) {
      const evt = this.audio.queue.shift()
      this.playScheduled(evt)
    }
  },

  playScheduled(evt) {
    const ctx = this.audio.ctx
    const startAt = evt.startAt
    const duration = evt.duration
    const velocity = evt.velocity

    // envelope
    const env = ctx.createGain()
    env.gain.setValueAtTime(0.0001, startAt)
    env.gain.linearRampToValueAtTime(velocity, startAt + 0.01) // quick blink attack
    env.gain.linearRampToValueAtTime(velocity * 0.35, startAt + 0.06)
    env.gain.linearRampToValueAtTime(0.0001, startAt + duration + 0.09)

    env.connect(this.audio.filter)

    if (evt.kind === "noise") {
      const src = ctx.createBufferSource()
      src.buffer = this.audio.noise

      const hp = ctx.createBiquadFilter()
      hp.type = "highpass"
      hp.frequency.value = 700
      src.connect(hp)
      hp.connect(env)

      src.start(startAt)
      src.stop(startAt + duration)
      return
    }

    const freq = Number(evt.pitch || 440.0)

    if (evt.waveform === "fm") {
      // Simple FM: carrier + modulator -> shimmering bell/pad
      const carrier = ctx.createOscillator()
      carrier.type = "sine"
      carrier.frequency.setValueAtTime(freq, startAt)

      const mod = ctx.createOscillator()
      mod.type = "sine"
      mod.frequency.setValueAtTime(freq * 2.0, startAt)

      const modGain = ctx.createGain()
      modGain.gain.setValueAtTime(Math.max(5.0, freq * 0.015), startAt)

      mod.connect(modGain)
      modGain.connect(carrier.frequency)

      carrier.connect(env)
      carrier.start(startAt)
      carrier.stop(startAt + duration + 0.12)
      mod.start(startAt)
      mod.stop(startAt + duration + 0.12)
      return
    }

    const osc = ctx.createOscillator()
    osc.type = evt.waveform || "triangle"
    osc.frequency.setValueAtTime(freq, startAt)

    // gentle shimmer for ambient
    if (evt.role === "ambient") {
      const lfo = ctx.createOscillator()
      const lfoGain = ctx.createGain()
      lfo.frequency.value = 5.2
      lfoGain.gain.value = 6.0
      lfo.connect(lfoGain)
      lfoGain.connect(osc.frequency)
      lfo.start(startAt)
      lfo.stop(startAt + duration + 0.1)
    }

    osc.connect(env)
    osc.start(startAt)
    osc.stop(startAt + duration + 0.12)
  },
}


