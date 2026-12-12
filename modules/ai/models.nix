{
  flake.modules.agent.codingModels = {
    providers = {
      deepseek = { };
      google = { };
      openai = { };
      zai-coding-cn = { };
    };

    models = {
      deepseek-flash = {
        provider = "deepseek";
        contextWindow = 1000000;
      };
      gemini-4-hydrogen = {
        provider = "google";
        contextWindow = 1048576;
      };
      gemini-4-neon = {
        provider = "google";
        contextWindow = 1048576;
      };
      # Use the GPT context window, not the smaller pricing tier.
      "gpt-6.3-astra" = {
        provider = "openai";
        contextWindow = 1050000;
      };
      "gpt-6.2-sol" = {
        provider = "openai";
        contextWindow = 1050000;
      };
      "glm-5.3-flash" = {
        provider = "zai-coding-cn";
        contextWindow = 1000000;
      };
      "glm-5.4" = {
        provider = "zai-coding-cn";
        contextWindow = 1000000;
      };
    };
  };
}
