export type Prompt = { id: string; text: string; reply: string }

declare module 'claude-code' {
  interface PluginState {
    'prompt-nav': {
      prompts: Shaped<Prompt[]>
      selected: Shaped<string>
      isOpen: Shaped<boolean>
      query: Shaped<string>
    }
  }
}
