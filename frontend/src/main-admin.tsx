import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import { setAppRuntimeMode } from './lib/firebaseMobile'
import AppAdmin from './admin/AppAdmin'

setAppRuntimeMode('admin')

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <AppAdmin />
  </StrictMode>,
)
