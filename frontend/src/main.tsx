import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import { setAppRuntimeMode } from './lib/firebaseMobile'
import AppMobile from './app/AppMobile'

setAppRuntimeMode('mobile')

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <AppMobile />
  </StrictMode>,
)
