import { useEffect, useRef, useState } from 'react'
import { MapPin, Camera, RotateCcw, CheckCircle2, AlertTriangle } from 'lucide-react'
import { Modal } from '../ui/Modal'
import { Button } from '../ui/Button'
import { useAuthStore } from '../../stores/authStore'
import { useClock, useClockLocations, getPosition, distanceM } from '../../hooks/useAttendance'

// Clock in: 1) location at the warehouse  2) live photo of the warehouse
// Clock out: location only.
// The photo can ONLY come from the live camera here — there is no way
// to pick a picture from the gallery.
export function ClockModal({ action, settings, onClose }) {
  const { user } = useAuthStore()
  const clock = useClock()
  const { data: locations } = useClockLocations()
  const [pos, setPos] = useState(null)
  const [posError, setPosError] = useState('')
  const [locating, setLocating] = useState(true)
  const [photo, setPhoto] = useState(null)          // { blob, url }

  const allowed = (locations || []).filter(w =>
    !settings?.clock_location_ids?.length || settings.clock_location_ids.includes(w.id))
  const nearest = pos && allowed.length
    ? allowed.map(w => ({ ...w, dist: distanceM(pos.latitude, pos.longitude, w.latitude, w.longitude) }))
        .sort((a, b) => a.dist - b.dist)[0]
    : null
  const inRange = nearest && nearest.dist <= (nearest.clock_radius_m || 200) + Math.min(pos?.accuracy || 0, 50)
  const preciseEnough = pos && (pos.accuracy || 0) <= 150

  async function locate() {
    setLocating(true); setPosError('')
    try { setPos(await getPosition()) } catch (e) { setPosError(e.message) }
    setLocating(false)
  }
  useEffect(() => { locate() }, [])

  const needPhoto = action === 'in'
  const ready = pos && preciseEnough && inRange && (!needPhoto || photo)

  async function submit() {
    try {
      await clock.mutateAsync({ action, position: pos, photo: photo?.blob })
      onClose()
    } catch { /* toast shown */ }
  }

  return (
    <Modal isOpen onClose={onClose} title={action === 'in' ? 'Clock in' : 'Clock out'}
      footer={<div className="flex gap-3">
        <Button variant="secondary" onClick={onClose} className="flex-1">Cancel</Button>
        <Button onClick={submit} loading={clock.isPending} disabled={!ready} className="flex-1">
          {action === 'in' ? 'Clock in now' : 'Clock out now'}
        </Button>
      </div>}>
      <div className="space-y-4">
        {/* Step 1: location */}
        <div className={`rounded-xl border p-3 ${inRange && preciseEnough ? 'border-green-200 bg-green-50' : posError || (pos && !inRange) ? 'border-red-200 bg-red-50' : 'border-gray-200 bg-gray-50'}`}>
          <p className="text-sm font-semibold text-gray-900 flex items-center gap-1.5"><MapPin size={16} />1. Your location</p>
          {locating ? (
            <p className="text-sm text-gray-600 mt-1">Finding your location…</p>
          ) : posError ? (
            <p className="text-sm text-red-700 mt-1">{posError}</p>
          ) : !allowed.length ? (
            <p className="text-sm text-red-700 mt-1">No clock-in location is set for your warehouse yet — ask the CEO.</p>
          ) : !preciseEnough ? (
            <p className="text-sm text-red-700 mt-1">Location not precise enough (±{Math.round(pos.accuracy)} m). Turn on GPS / high accuracy, step near a window or outside, and try again.</p>
          ) : inRange ? (
            <p className="text-sm text-green-800 mt-1 flex items-center gap-1.5"><CheckCircle2 size={15} />At {nearest.name} ({Math.round(nearest.dist)} m away)</p>
          ) : (
            <p className="text-sm text-red-700 mt-1">You are {nearest.dist >= 1000 ? `${(nearest.dist / 1000).toFixed(1)} km` : `${Math.round(nearest.dist)} m`} from {nearest.name}. You must be at the warehouse to clock {action}.</p>
          )}
          {!locating && !(inRange && preciseEnough) && (
            <button onClick={locate} className="mt-2 text-xs font-semibold text-gray-700 underline">Try again</button>
          )}
        </div>

        {/* Step 2: live photo */}
        {needPhoto && (
          <div className="rounded-xl border border-gray-200 p-3">
            <p className="text-sm font-semibold text-gray-900 flex items-center gap-1.5 mb-2"><Camera size={16} />2. Live photo of the warehouse</p>
            {photo ? (
              <div>
                <img src={photo.url} alt="Warehouse photo taken now" className="w-full rounded-lg" />
                <button onClick={() => { URL.revokeObjectURL(photo.url); setPhoto(null) }}
                  className="mt-2 inline-flex items-center gap-1 text-xs font-semibold text-gray-700"><RotateCcw size={13} />Retake</button>
              </div>
            ) : (
              <LiveCamera
                caption={`${user?.name || ''} · ${nearest?.name || 'Warehouse'}`}
                onCapture={(blob) => setPhoto({ blob, url: URL.createObjectURL(blob) })} />
            )}
          </div>
        )}
        <p className="text-[11px] text-gray-400">The time is taken from the server, not your phone.</p>
      </div>
    </Modal>
  )
}

// Live camera (back camera by preference). Captures a frame with a
// caption burned in; no gallery / file picker exists.
function LiveCamera({ caption, onCapture }) {
  const videoRef = useRef(null)
  const streamRef = useRef(null)
  const [error, setError] = useState('')
  const [live, setLive] = useState(false)

  useEffect(() => {
    let cancelled = false
    async function start() {
      try {
        if (!navigator.mediaDevices?.getUserMedia) throw new Error('This phone/browser cannot open the camera here')
        const stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: { ideal: 'environment' }, width: { ideal: 1280 } }, audio: false,
        })
        if (cancelled) { stream.getTracks().forEach(t => t.stop()); return }
        streamRef.current = stream
        if (videoRef.current) { videoRef.current.srcObject = stream; await videoRef.current.play().catch(() => {}) }
        setLive(true)
      } catch (e) {
        setError(e?.name === 'NotAllowedError'
          ? 'Camera is blocked — allow camera for this app in your phone settings, then reopen Clock in'
          : e?.message || 'Could not open the camera')
      }
    }
    start()
    return () => { cancelled = true; streamRef.current?.getTracks().forEach(t => t.stop()) }
  }, [])

  function capture() {
    const v = videoRef.current
    if (!v || !v.videoWidth) return
    const scale = Math.min(1, 1024 / Math.max(v.videoWidth, v.videoHeight))
    const w = Math.round(v.videoWidth * scale), h = Math.round(v.videoHeight * scale)
    const c = document.createElement('canvas'); c.width = w; c.height = h
    const ctx = c.getContext('2d')
    ctx.drawImage(v, 0, 0, w, h)
    // Burn in who / where / when, so the photo explains itself
    const stamp = `${caption} · ${new Date().toLocaleString('en-NG', { timeZone: 'Africa/Lagos', dateStyle: 'medium', timeStyle: 'short' })}`
    const fs = Math.max(14, Math.round(w / 40))
    ctx.fillStyle = 'rgba(0,0,0,0.55)'; ctx.fillRect(0, h - fs * 2, w, fs * 2)
    ctx.fillStyle = '#fff'; ctx.font = `600 ${fs}px sans-serif`; ctx.fillText(stamp, fs * 0.6, h - fs * 0.65, w - fs * 1.2)
    c.toBlob((blob) => {
      if (!blob) return
      streamRef.current?.getTracks().forEach(t => t.stop())
      onCapture(blob)
    }, 'image/jpeg', 0.72)
  }

  if (error) return <p className="text-sm text-red-700 flex gap-1.5"><AlertTriangle size={16} className="shrink-0" />{error}</p>
  return (
    <div>
      <div className="relative rounded-lg overflow-hidden bg-black aspect-[4/3]">
        <video ref={videoRef} playsInline muted className="w-full h-full object-cover" />
        {!live && <p className="absolute inset-0 flex items-center justify-center text-sm text-white/80">Opening camera…</p>}
      </div>
      <Button className="w-full mt-2" onClick={capture} disabled={!live}><Camera size={16} className="mr-1" />Take photo</Button>
    </div>
  )
}
