import { createRoot } from 'react-dom/client';
import App from './App';
// Tokens first (custom properties only), then the component styles.
import './theme.css';
import './styles.css';

createRoot(document.getElementById('root')!).render(<App />);
