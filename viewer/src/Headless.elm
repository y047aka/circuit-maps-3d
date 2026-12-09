port module Headless exposing (main)

{-| The viewer's checks with no browser: what [`Circuit.Checks`](Circuit-Checks) says of
each geometry, the same function the viewer's page calls, run under Node by
`viewer/checks.mjs` (`nix run .#check`).

It is handed every circuit at once, as flags: `[{word, geometry, spec}]`, the files'
text as they stand, `spec` null where a circuit has none. It answers once, on
`checked`, and does nothing else: reading files and deciding the exit code are the
runner's.

A file that does not read is answered as one `Fail`, as the page shows it.

-}

import Circuit.Checks as Checks exposing (Check, Status(..))
import Circuit.Geometry as Geometry
import Circuit.Spec as Spec
import Circuit.Track as Track
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)


port checked : Value -> Cmd msg


type alias Given =
    { word : String
    , geometry : String
    , spec : Maybe String
    }


main : Program Value () Never
main =
    Platform.worker
        { init = \flags -> ( (), checked (answer flags) )
        , update = \_ model -> ( model, Cmd.none )
        , subscriptions = \_ -> Sub.none
        }


answer : Value -> Value
answer flags =
    case Decode.decodeValue (Decode.list given) flags of
        Ok circuits ->
            Encode.list circuit circuits

        Err error ->
            Encode.object [ ( "error", Encode.string (Decode.errorToString error) ) ]


given : Decoder Given
given =
    Decode.map3 Given
        (Decode.field "word" Decode.string)
        (Decode.field "geometry" Decode.string)
        (Decode.field "spec" (Decode.nullable Decode.string))


circuit : Given -> Value
circuit { word, geometry, spec } =
    Encode.object
        [ ( "word", Encode.string word )
        , ( "checks", Encode.list check (checks word geometry spec) )
        ]


checks : String -> String -> Maybe String -> List Check
checks word geometryText specText =
    let
        unread file error =
            { status = Fail, title = file ++ " does not read", detail = Decode.errorToString error }
    in
    case Decode.decodeString Geometry.decoder geometryText of
        Err error ->
            [ unread (word ++ ".geojson") error ]

        Ok geometry ->
            case Maybe.map (Decode.decodeString Spec.decoder) specText of
                Just (Err error) ->
                    unread "spec.json" error :: Checks.run geometry Nothing (Track.fromGeometry geometry)

                read ->
                    Checks.run geometry (Maybe.andThen Result.toMaybe read) (Track.fromGeometry geometry)


check : Check -> Value
check { status, title, detail } =
    Encode.object
        [ ( "status", Encode.string (statusName status) )
        , ( "title", Encode.string title )
        , ( "detail", Encode.string detail )
        ]


statusName : Status -> String
statusName status =
    case status of
        Pass ->
            "pass"

        Warn ->
            "warn"

        Fail ->
            "fail"

        Info ->
            "info"
