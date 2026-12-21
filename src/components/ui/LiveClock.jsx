import { useEffect, useState } from 'react'
import { Clock } from 'lucide-react'
import { TZ, now } from '../../lib/lagosTime'

// Ticks once a second, always in Nigerian time (WAT), whatever time zone
// the phone is set to. Uses the server-corrected clock from lagosTime.
function useNow() {
  const [t, setT] = useState(now)
  useEffect(() => {
    const id = setInterval(() => setT(now()), 1000)
    return () => clearInterval(id)
  }, [])
  return t
}

const fmt = (d, opts) => d.toLocaleString('en-NG', { timeZone: TZ, ...opts })

// variant:
//  'bar'   — compact, two lines, for page top bars
//  'dark'  — dashboard header (dark background)
//  'light' — light header, one line
//  'onBrand' — login screen (coloured background)
export function LiveClock({ variant = 'bar', className = '' }) {
  const d = useNow()
  const time = fmt(d, { hour: 'numeric', minute: '2-digit', hour12: true }).toUpperCase()
  const timeSecs = fmt(d, { hour: 'numeric', minute: '2-digit', second: '2-digit', hour12: true }).toUpperCase()
  const dateShort = fmt(d, { weekday: 'short', day: 'numeric', month: 'short' })
  const dateLong = fmt(d, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })

  if (variant === 'bar') {
    return (
      <div className={`text-right leading-tight shrink-0 tabular-nums ${className}`} aria-label={`${dateLong}, ${time} Nigerian time`}>
        <p className="text-xs font-semibold text-gray-900 whitespace-nowrap">{time}</p>
        <p className="text-[10px] text-gray-500 whitespace-nowrap">{dateShort}</p>
      </div>
    )
  }
  if (variant === 'dark') {
    return (
      <div className={`mt-3 inline-flex items-center gap-2 rounded-xl bg-white/10 px-3 py-1.5 tabular-nums ${className}`}>
        <Clock size={14} className="text-yellow-400 shrink-0" />
        <span className="text-sm font-semibold text-white whitespace-nowrap">{timeSecs}</span>
        <span className="text-xs text-gray-300 truncate">{dateLong} · WAT</span>
      </div>
    )
  }
  if (variant === 'onBrand') {
    return (
      <p className={`text-sm text-white/90 tabular-nums ${className}`}>
        {dateLong} · <span className="font-semibold">{time}</span> WAT
      </p>
    )
  }
  return (
    <div className={`inline-flex items-center gap-1.5 text-[13px] text-mute tabular-nums whitespace-nowrap ${className}`}>
      <Clock size={13} className="shrink-0" />
      <span className="font-semibold text-charcoal">{time}</span>
      <span>· {dateShort} {fmt(d, { year: 'numeric' })}</span>
    </div>
  )
}
