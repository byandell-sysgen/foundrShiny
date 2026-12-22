# foundr App for foundr package

foundr App for foundr package

## Usage

``` r
foundrApp(store = NULL, customSettings = NULL)

foundrServer(
  id,
  traitData = NULL,
  traitSignal = NULL,
  traitStats = NULL,
  customSettings = NULL,
  traitModule = NULL,
  store = NULL
)

foundrInput(id)

foundrOutput(id)
```

## Arguments

- store:

  optional \[FounderData::foundrStore()\] object; when supplied,
  populates any \`NULL\` \`traitData\`, \`traitSignal\`, \`traitStats\`,
  and \`traitModule\` arguments.

- customSettings:

  list of custom settings

- id:

  identifier for shiny reactive

- traitData, traitSignal, traitStats, traitModule:

  static objects or a \[FounderData::foundrStore()\] (\`foundr_store\`)
  object
