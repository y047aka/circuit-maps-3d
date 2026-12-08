/**
 * A surface Elm drags on. Elm cannot call `setPointerCapture`, and without it
 * the pointer's moves go to whatever is under it once it leaves the surface;
 * captured, every move and the release come back here. The right button is
 * captured too (it pans), so the menu it would open is stopped.
 */
export class DragSurface extends HTMLElement {
  constructor() {
    super();
    this.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 && e.button !== 2) return;
      this.setPointerCapture(e.pointerId);
      this.focus({ preventScroll: true });
    });
    this.addEventListener("contextmenu", (e) => e.preventDefault());
  }
}

customElements.define("drag-surface", DragSurface);
