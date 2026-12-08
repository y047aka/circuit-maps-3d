module Circuit.Spec exposing (Spec, Figure, Stretch, decoder, centerline, intermediates)

{-| A circuit's spec, `circuits/<word>/spec.json`, as far as the viewer reads it: the
lengths and lines read off the series' circuit map, and the sectors (or, at Le Mans, the
zones) and the colours the map prints them in.

@docs Spec, Figure, Stretch, decoder, centerline, intermediates

-}

import Json.Decode as Decode exposing (Decoder)


type alias Spec =
    { circuit : Maybe String
    , season : Maybe Int
    , issued : Maybe String
    , lengths : List ( String, Figure )
    , lines : List ( String, Figure )
    , sectors : List Stretch
    , zones : List Stretch
    , corners : Maybe Int
    }


{-| A figure as the spec writes it twice: in metres, and as the map printed it.
-}
type alias Figure =
    { metres : Float
    , printed : Maybe String
    }


type alias Stretch =
    { name : String
    , from : String
    , to : String
    , colour : Maybe String
    }


decoder : Decoder Spec
decoder =
    Decode.map8 Spec
        (optional "circuit" Decode.string)
        (optional "season" Decode.int)
        (optional "issued" Decode.string)
        (listed "lengths" (Decode.keyValuePairs figure))
        (listed "lines" (Decode.keyValuePairs figure))
        (listed "sectors" (Decode.list stretch))
        (listed "zones" (Decode.list stretch))
        (optional "corners" Decode.int)


figure : Decoder Figure
figure =
    Decode.map2 Figure
        (Decode.field "metres" Decode.float)
        (optional "printed" Decode.string)


stretch : Decoder Stretch
stretch =
    Decode.map4 Stretch
        (Decode.field "name" Decode.string)
        (Decode.oneOf [ Decode.field "from" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "to" Decode.string, Decode.succeed "" ])
        (optional "colour" Decode.string)


{-| The lap the survey is stretched to.
-}
centerline : Spec -> Maybe Float
centerline spec =
    lookup "centerline" spec.lengths


{-| The intermediate lines the geometry's `sectors` are implied by: `intermediate1`,
`intermediate2` and every line numbered after them without a gap, as `Circuit.figuresOf`
reads them -- three sectors from two lines, four at Suzuka from three. Fewer than two is
none.
-}
intermediates : Spec -> Maybe (List Float)
intermediates spec =
    let
        from n =
            case lookup ("intermediate" ++ String.fromInt n) spec.lines of
                Just metres ->
                    metres :: from (n + 1)

                Nothing ->
                    []

        lines =
            from 1
    in
    if List.length lines < 2 then
        Nothing

    else
        Just lines


lookup : String -> List ( String, Figure ) -> Maybe Float
lookup name =
    List.filter (\( key, _ ) -> key == name) >> List.head >> Maybe.map (Tuple.second >> .metres)


optional : String -> Decoder a -> Decoder (Maybe a)
optional name decoder_ =
    Decode.oneOf [ Decode.field name (Decode.map Just decoder_), Decode.succeed Nothing ]


listed : String -> Decoder (List a) -> Decoder (List a)
listed name decoder_ =
    Decode.oneOf [ Decode.field name decoder_, Decode.succeed [] ]
