module Circuit.Geometry exposing
    ( Geometry, Feature, Properties, Place
    , decoder
    )

{-| A published geometry as `geometry/<word>.geojson` holds it (README's "GeoJSON
profile"), read leniently: every property is optional and a feature of an unknown
role is kept, so a file under review still opens however wrong it is. What is wrong
with it is [`Circuit.Checks`](Circuit-Checks)'s to say, not this decoder's.

The pipeline's own reader, `src/Geometry.flix`, is the one that refuses.

@docs Geometry, Feature, Properties, Place
@docs decoder

-}

import Json.Decode as Decode exposing (Decoder)


type alias Geometry =
    { outline : Maybe Feature
    , pitLane : Maybe Feature
    , roles : List String
    }


{-| A place in WGS84 degrees.
-}
type alias Place =
    { lat : Float
    , lon : Float
    }


type alias Feature =
    { role : String
    , coordinates : List Place
    , properties : Properties
    }


type alias Properties =
    { circuit : Maybe String
    , basis : Maybe String
    , source : Maybe String
    , license : Maybe String
    , surveyedAt : Maybe String
    , direction : Maybe String
    , lapLength : Maybe Float
    , surveyedLength : Maybe Float
    , sectors : Maybe { source : Maybe String, stretches : List Float }
    , frame : Maybe { origin : Place, parallel : Float }
    , metres : Maybe (List Float)
    , elevation : Maybe { source : Maybe String, license : Maybe String, datum : Maybe String }
    , heights : Maybe (List Float)
    }


decoder : Decoder Geometry
decoder =
    Decode.field "features" (Decode.list feature)
        |> Decode.map
            (\features ->
                { outline = find "outline" features
                , pitLane = find "pit_lane" features
                , roles = List.map .role features
                }
            )


find : String -> List Feature -> Maybe Feature
find role =
    List.filter (\one -> one.role == role) >> List.head


feature : Decoder Feature
feature =
    Decode.map3 Feature
        (Decode.oneOf [ Decode.at [ "properties", "role" ] Decode.string, Decode.succeed "" ])
        (Decode.oneOf
            [ Decode.at [ "geometry", "coordinates" ] (Decode.list position)
            , Decode.succeed []
            ]
        )
        (Decode.oneOf [ Decode.field "properties" properties, Decode.succeed noProperties ])


{-| A GeoJSON position is longitude first.
-}
position : Decoder Place
position =
    Decode.map2 (\lon lat -> { lat = lat, lon = lon })
        (Decode.index 0 Decode.float)
        (Decode.index 1 Decode.float)


properties : Decoder Properties
properties =
    Decode.succeed Properties
        |> with "circuit" Decode.string
        |> with "basis" Decode.string
        |> with "source" Decode.string
        |> with "license" Decode.string
        |> with "surveyed_at" Decode.string
        |> with "direction" Decode.string
        |> with "lap_length_m" Decode.float
        |> with "surveyed_length_m" Decode.float
        |> with "sectors"
            (Decode.map2 (\source stretches -> { source = source, stretches = stretches })
                (optional "source" Decode.string)
                (Decode.field "stretches" (Decode.list Decode.float))
            )
        |> with "frame"
            (Decode.map2 (\origin parallel -> { origin = origin, parallel = parallel })
                (Decode.field "origin"
                    (Decode.map2 Place (Decode.field "lat" Decode.float) (Decode.field "lon" Decode.float))
                )
                (Decode.field "parallel" Decode.float)
            )
        |> with "metres" (Decode.list Decode.float)
        |> with "elevation"
            (Decode.map3 (\source license datum -> { source = source, license = license, datum = datum })
                (optional "source" Decode.string)
                (optional "license" Decode.string)
                (optional "datum" Decode.string)
            )
        |> with "elevation_m" (Decode.list Decode.float)


noProperties : Properties
noProperties =
    Properties Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing


with : String -> Decoder a -> Decoder (Maybe a -> b) -> Decoder b
with name decoder_ =
    Decode.map2 (|>) (optional name decoder_)


optional : String -> Decoder a -> Decoder (Maybe a)
optional name decoder_ =
    Decode.oneOf [ Decode.field name (Decode.map Just decoder_), Decode.succeed Nothing ]
