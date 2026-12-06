capabilities: {
  imports = with capabilities; [
    codingModels
    environmentAwareness
    localDiagnostics
    nixLookup
    obeliskSkill
    reaSkill
    reaMcp
    webSearch
  ];

  modelSelection = {
    models = [
      "deepseek-flash"
      "gemini-4-hydrogen"
      "gemini-4-neon"
      "gpt-6.2-astra"
      "gpt-6.2-sol"
      "glm-5.3-flash"
      "glm-5.4"
    ];
    default = "glm-5.3-flash";
  };
}
