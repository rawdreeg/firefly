// FireflySwarmViz LiveView hook (Canvas)
//
// Renders a simple glowing "swarm" visualization:
// - One particle per connected device (Presence)
// - Particles pulse when their device plays a note
// - Subtle global tempo pulse on each beat

function hash01(str) {
  // deterministic 0..1 hash
  let h = 2166136261
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i)
    h = Math.imul(h, 16777619)
  }
  // unsigned -> 0..1
  return (h >>> 0) / 4294967295
}

export const FireflySwarmViz = {
  mounted() {
    this.canvas = this.el
    this.ctx = this.canvas.getContext("2d")

    this.state = {
      selfId: this.canvas.dataset.selfId || null,
      particles: new Map(), // id -> {x,y,vx,vy,color,role,pulseAt}
      beatAt: 0,
      raf: null,
    }

    this.resize = () => {
      const rect = this.canvas.getBoundingClientRect()
      const dpr = window.devicePixelRatio || 1
      this.canvas.width = Math.floor(rect.width * dpr)
      this.canvas.height = Math.floor(rect.height * dpr)
      this.ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
    }

    window.addEventListener("resize", this.resize, {passive: true})
    this.resize()
    this.syncFromDataset()

    this.handleEvent("swarm:beat", _payload => {
      this.state.beatAt = performance.now()
    })

    this.handleEvent("swarm:note", evt => {
      const id = evt.firefly_id
      const p = this.state.particles.get(id)
      if (p) p.pulseAt = performance.now()
    })

    const tick = () => {
      this.updatePhysics()
      this.renderFrame()
      this.state.raf = requestAnimationFrame(tick)
    }
    this.state.raf = requestAnimationFrame(tick)
  },

  updated() {
    this.state.selfId = this.canvas.dataset.selfId || null
    this.syncFromDataset()
  },

  destroyed() {
    window.removeEventListener("resize", this.resize)
    if (this.state.raf) cancelAnimationFrame(this.state.raf)
  },

  syncFromDataset() {
    let list = []
    try {
      list = JSON.parse(this.canvas.dataset.fireflies || "[]")
    } catch (_e) {
      list = []
    }

    const keep = new Set()
    for (const f of list) {
      keep.add(f.id)
      if (!this.state.particles.has(f.id)) {
        const a = hash01(f.id + ":x")
        const b = hash01(f.id + ":y")
        this.state.particles.set(f.id, {
          id: f.id,
          role: f.role || "melody",
          color: f.color || "#ffb86c",
          x: 0.1 + 0.8 * a,
          y: 0.1 + 0.8 * b,
          vx: (hash01(f.id + ":vx") - 0.5) * 0.0008,
          vy: (hash01(f.id + ":vy") - 0.5) * 0.0008,
          pulseAt: 0,
        })
      } else {
        const p = this.state.particles.get(f.id)
        p.role = f.role || p.role
        p.color = f.color || p.color
      }
    }

    for (const id of this.state.particles.keys()) {
      if (!keep.has(id)) this.state.particles.delete(id)
    }
  },

  updatePhysics() {
    // gentle drifting with bounds
    for (const p of this.state.particles.values()) {
      p.x += p.vx * 16
      p.y += p.vy * 16

      if (p.x < 0.08 || p.x > 0.92) p.vx *= -1
      if (p.y < 0.12 || p.y > 0.88) p.vy *= -1
    }
  },

  renderFrame() {
    const ctx = this.ctx
    const w = this.canvas.clientWidth
    const h = this.canvas.clientHeight

    ctx.clearRect(0, 0, w, h)

    // background gradient
    const g = ctx.createLinearGradient(0, 0, 0, h)
    g.addColorStop(0, "#050716")
    g.addColorStop(1, "#0a0e27")
    ctx.fillStyle = g
    ctx.fillRect(0, 0, w, h)

    const now = performance.now()
    const beatPulse = Math.max(0, 1 - (now - this.state.beatAt) / 180)

    // subtle tempo wash
    if (beatPulse > 0) {
      ctx.globalAlpha = 0.08 * beatPulse
      ctx.fillStyle = "#f1fa8c"
      ctx.fillRect(0, 0, w, h)
      ctx.globalAlpha = 1
    }

    // draw connections between recently pulsing fireflies
    const recent = []
    for (const p of this.state.particles.values()) {
      const pulse = Math.max(0, 1 - (now - p.pulseAt) / 320)
      if (pulse > 0.05) recent.push({p, pulse})
    }

    ctx.lineWidth = 1
    for (let i = 0; i < recent.length; i++) {
      for (let j = i + 1; j < recent.length; j++) {
        const a = recent[i]
        const b = recent[j]
        const ax = a.p.x * w
        const ay = a.p.y * h
        const bx = b.p.x * w
        const by = b.p.y * h
        const dx = ax - bx
        const dy = ay - by
        const dist = Math.sqrt(dx * dx + dy * dy)
        const strength = Math.max(0, 1 - dist / Math.min(w, h))
        const alpha = 0.12 * strength * Math.min(a.pulse, b.pulse)
        if (alpha < 0.01) continue
        ctx.strokeStyle = `rgba(241,250,140,${alpha})`
        ctx.beginPath()
        ctx.moveTo(ax, ay)
        ctx.lineTo(bx, by)
        ctx.stroke()
      }
    }

    // draw particles
    for (const p of this.state.particles.values()) {
      const cx = p.x * w
      const cy = p.y * h

      const pulse = Math.max(0, 1 - (now - p.pulseAt) / 500)
      const isSelf = this.state.selfId && p.id === this.state.selfId

      const r = 4 + (isSelf ? 1.5 : 0) + 10 * pulse
      const glow = 0.25 + 0.55 * pulse + (isSelf ? 0.18 : 0)

      ctx.globalAlpha = glow
      ctx.fillStyle = p.color
      ctx.beginPath()
      ctx.arc(cx, cy, r, 0, Math.PI * 2)
      ctx.fill()

      ctx.globalAlpha = 1
      ctx.fillStyle = "rgba(255,255,255,0.12)"
      ctx.beginPath()
      ctx.arc(cx, cy, 1.2, 0, Math.PI * 2)
      ctx.fill()
    }
  },
}


