const controls = [...document.querySelectorAll('[data-screen]')];
const image = document.querySelector('#preview-image');
const caption = document.querySelector('#preview-caption');

for (const control of controls) {
  control.addEventListener('click', (event) => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();

    for (const item of controls) {
      const active = item === control;
      item.classList.toggle('is-active', active);
      if (active) item.setAttribute('aria-current', 'true');
      else item.removeAttribute('aria-current');
    }
    image.alt = control.dataset.alt;
    image.src = control.href;
    caption.textContent = control.dataset.caption;
  });
}
