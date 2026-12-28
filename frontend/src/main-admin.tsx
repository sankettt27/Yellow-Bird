import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import { setAppRuntimeMode } from './lib/firebaseMobile'
import AppAdmin from './admin/AppAdmin'

const isRiderOnlyDomain =
  typeof window !== 'undefined' && window.location.hostname === 'skh-transit.vercel.app'

if (isRiderOnlyDomain) {
  window.location.replace('/')
} else {
  setAppRuntimeMode('admin')

  createRoot(document.getElementById('root')!).render(
    <StrictMode>
      <AppAdmin />
    </StrictMode>,
  )
}
