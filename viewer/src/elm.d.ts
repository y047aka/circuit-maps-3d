// `vite-plugin-elm` creates these modules during the build and ships no
// ambient declaration for them.
declare module "*.elm" {
  export const Elm: {
    Main: {
      init(options?: { node?: HTMLElement | null; flags?: unknown }): unknown;
    };
  };
}
