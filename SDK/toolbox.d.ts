// Include this file with your editor's tsconfig. Only compiled JS belongs in the .zbox file.
export {};

type Capability = 'settings.read' | 'settings.open' | 'storage.readText' | 'storage.writeText' |
                  'clipboard.writeText' | 'file.export';
type Preferences = Record<string, string | number | boolean>;
type Context = {language: string; theme: 'light' | 'dark'; icon?: string};
type Subscribe<T> = (listener: (value: T) => void) => () => void;
type ActionValues = Record<string, string>;

declare global {
  interface Window {
    readonly toolbox: {
      readonly bridgeVersion: 1;
      getContext(): Promise<Context>;
      onContextChanged: Subscribe<Context>;
      readonly capabilities: {get(): Promise<Capability[]>; onChanged: Subscribe<Capability[]>};
      readonly settings: {
        get(): Promise<Preferences>;
        open(): Promise<true>;
        onChanged: Subscribe<Preferences>;
      };
      readonly lifecycle: {
        ready(): Promise<true>;
        setDirty(unsaved: boolean): Promise<true>;
        onOpen: Subscribe<{id: string; readClipboard: false}>;
        onResume: Subscribe<void>;
        onClockChanged: Subscribe<void>;
      };
      readonly actions: {
        register(id: string, handler: (args: Readonly<ActionValues>) => ActionValues | Promise<ActionValues>): () => void;
      };
      readonly clipboard: {writeText(value: string): Promise<true>};
      readonly storage: {
        readText(key: string): Promise<string | null>;
        writeText(key: string, value: string): Promise<true>;
      };
      readonly transfer: {
        begin(byteLength: number): Promise<string>;
        append(value: {id: string; offset: number; data: string}): Promise<true>;
        discard(id: string): Promise<true>;
      };
      readonly files: {saveExport(suggestedName: string, transferID: string): Promise<string>};
    };
  }
}
