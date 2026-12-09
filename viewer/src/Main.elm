module Main exposing (main)

{-| The circuit viewer: every circuit the working tree holds, read straight off
`geometry/<word>.geojson` and `circuits/<word>/spec.json` as `viewer/data.ts` answers
them, raised in 3D and read against its spec -- for reviewing a geometry before it is
published. The circuit is named by the URL's fragment (`#monza`), so a link points a
reviewer at one.
-}

import Angle
import Browser
import Browser.Dom
import Browser.Events
import Browser.Navigation as Nav
import Circuit.Checks as Checks exposing (Status(..))
import Circuit.Geometry as Geometry exposing (Geometry)
import Circuit.Shape as Shape
import Circuit.Spec as Spec exposing (Spec)
import Circuit.Track as Track exposing (Track)
import Html exposing (Html, a, button, div, h1, h2, input, label, li, option, p, section, select, span, table, tbody, td, text, th, tr, ul)
import Html.Attributes as HA exposing (class, href)
import Html.Events as HE exposing (onClick, onInput)
import Http
import Json.Decode as Decode exposing (Decoder)
import Length
import Task
import Url exposing (Url)
import View.Profile as Profile
import View.Track3d as Track3d exposing (Camera, Layers)


main : Program () Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = UrlChanged
        }



-- MODEL


type Remote a
    = Loading
    | Failed String
    | Loaded a


type alias Manifest =
    { base : Maybe String
    , circuits : List Entry
    }


type alias Entry =
    { word : String
    , geometry : Bool
    , spec : Bool
    , base : Bool
    }


type alias Shown =
    { word : String
    , geometry : Remote Geometry
    , spec : Remote (Maybe Spec)
    , base : Remote (Maybe Geometry)
    }


type alias Model =
    { key : Nav.Key
    , manifest : Remote Manifest
    , shown : Maybe Shown
    , camera : Camera
    , steep : Float
    , layers : Layers
    , cursor : Maybe Float
    , drag : Maybe Drag
    , stage : { width : Float, height : Float }
    , opened : String
    }


type alias Drag =
    { pointer : Int
    , mode : DragMode
    , x : Float
    , y : Float
    }


type DragMode
    = Turning
    | Panning


init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
init _ url key =
    let
        ( word, camera ) =
            opening (Maybe.withDefault "" url.fragment)
    in
    ( { key = key
      , opened = word
      , manifest = Loading
      , shown = Nothing
      , camera = Maybe.withDefault Track3d.initCamera camera
      , steep = 1
      , layers =
            { pitLane = True
            , risers = True
            , points = False
            , lines = True
            , sectors = True
            , arrows = True
            , base = True
            }
      , cursor = Nothing
      , drag = Nothing
      , stage = { width = 1200, height = 600 }
      }
    , Cmd.batch [ fetchManifest, measureStage ]
    )



-- UPDATE


type Msg
    = LinkClicked Browser.UrlRequest
    | UrlChanged Url
    | GotManifest (Result Http.Error Manifest)
    | GotGeometry String (Result Http.Error Geometry)
    | GotSpec String (Result Http.Error (Maybe Spec))
    | GotBase String (Result Http.Error (Maybe Geometry))
    | Reload
    | Choose String
    | Grab Int Int Bool Float Float
    | Move Int Float Float
    | Drop Int
    | Wheel Float
    | Key String
    | ResetView
    | TopView
    | Zoom Float
    | SetSteep Float
    | Toggle (Layers -> Bool) (Layers -> Bool -> Layers)
    | SetCursor Float
    | ClearCursor
    | Resized
    | GotStage (Result Browser.Dom.Error Browser.Dom.Element)


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        LinkClicked (Browser.Internal url) ->
            ( model, Nav.pushUrl model.key (Url.toString url) )

        LinkClicked (Browser.External url) ->
            ( model, Nav.load url )

        UrlChanged url ->
            case ( model.manifest, Maybe.map opening url.fragment ) of
                ( Loaded manifest, Just ( word, camera ) ) ->
                    show manifest word { model | camera = Maybe.withDefault model.camera camera }

                _ ->
                    ( model, Cmd.none )

        GotManifest (Ok manifest) ->
            let
                withManifest =
                    { model | manifest = Loaded manifest }
            in
            case Maybe.map .word model.shown of
                Just word ->
                    -- A reload keeps the circuit on screen.
                    show manifest word withManifest

                Nothing ->
                    show manifest model.opened withManifest

        GotManifest (Err error) ->
            ( { model | manifest = Failed (httpError error) }, Cmd.none )

        GotGeometry word result ->
            ( mapShown word (\s -> { s | geometry = remote result }) model, measureStage )

        GotSpec word result ->
            ( mapShown word (\s -> { s | spec = remote result }) model, Cmd.none )

        GotBase word result ->
            ( mapShown word (\s -> { s | base = remote result }) model, Cmd.none )

        Reload ->
            ( model, fetchManifest )

        Choose word ->
            ( model, Nav.pushUrl model.key ("#" ++ word) )

        Grab pointer button shift x y ->
            ( { model
                | drag =
                    Just
                        { pointer = pointer
                        , mode =
                            if button == 2 || shift then
                                Panning

                            else
                                Turning
                        , x = x
                        , y = y
                        }
              }
            , Cmd.none
            )

        Move pointer x y ->
            case model.drag of
                Just drag ->
                    if drag.pointer /= pointer then
                        ( model, Cmd.none )

                    else
                        let
                            dx =
                                x - drag.x

                            dy =
                                y - drag.y

                            camera =
                                case drag.mode of
                                    Turning ->
                                        Track3d.rotate dx dy model.camera

                                    Panning ->
                                        Track3d.panBy model.stage.width dx dy model.camera
                        in
                        ( { model | camera = camera, drag = Just { drag | x = x, y = y } }, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        Drop pointer ->
            if Maybe.map .pointer model.drag == Just pointer then
                ( { model | drag = Nothing }, Cmd.none )

            else
                ( model, Cmd.none )

        Wheel deltaY ->
            ( { model | camera = Track3d.zoomBy (e ^ (negate deltaY * 0.0015)) model.camera }, Cmd.none )

        Key key ->
            let
                camera =
                    case key of
                        "ArrowLeft" ->
                            Track3d.rotate -20 0 model.camera

                        "ArrowRight" ->
                            Track3d.rotate 20 0 model.camera

                        "ArrowUp" ->
                            Track3d.rotate 0 20 model.camera

                        "ArrowDown" ->
                            Track3d.rotate 0 -20 model.camera

                        "+" ->
                            Track3d.zoomBy 1.25 model.camera

                        "=" ->
                            Track3d.zoomBy 1.25 model.camera

                        "-" ->
                            Track3d.zoomBy 0.8 model.camera

                        "0" ->
                            Track3d.initCamera

                        _ ->
                            model.camera
            in
            ( { model | camera = camera }, Cmd.none )

        ResetView ->
            ( { model | camera = Track3d.initCamera }, Cmd.none )

        TopView ->
            ( { model | camera = Track3d.topDown model.camera }, Cmd.none )

        Zoom factor ->
            ( { model | camera = Track3d.zoomBy factor model.camera }, Cmd.none )

        SetSteep steep ->
            ( { model | steep = steep }, Cmd.none )

        Toggle get set ->
            ( { model | layers = set model.layers (not (get model.layers)) }, Cmd.none )

        SetCursor metres ->
            ( { model | cursor = Just metres }, Cmd.none )

        ClearCursor ->
            ( { model | cursor = Nothing }, Cmd.none )

        Resized ->
            ( model, measureStage )

        GotStage (Ok element) ->
            ( { model | stage = { width = element.element.width, height = element.element.height } }, Cmd.none )

        GotStage (Err _) ->
            ( model, Cmd.none )


{-| The fragment a link opens: the circuit's word, and after a slash how to look at it.
`#monza/plan` opens Monza straight down, north up, as the flat map is read; the
snapshots are taken through it (`viewer/snapshot.mjs`), so a link and a snapshot see
the same thing.
-}
opening : String -> ( String, Maybe Camera )
opening fragment =
    case String.split "/" fragment of
        [ word, "plan" ] ->
            ( word, Just (Track3d.topDown Track3d.initCamera) )

        word :: _ ->
            ( word, Nothing )

        [] ->
            ( fragment, Nothing )


show : Manifest -> String -> Model -> ( Model, Cmd Msg )
show manifest word model =
    case List.filter (\entry -> entry.word == word) manifest.circuits |> List.head of
        Just entry ->
            let
                sameCircuit =
                    Maybe.map .word model.shown == Just word
            in
            ( { model
                | shown = Just { word = word, geometry = Loading, spec = Loading, base = Loading }
                , cursor =
                    if sameCircuit then
                        model.cursor

                    else
                        Nothing
              }
            , Cmd.batch
                [ if entry.geometry then
                    Http.get { url = "geometry/" ++ word ++ ".geojson", expect = Http.expectJson (GotGeometry word) Geometry.decoder }

                  else
                    Task.succeed () |> Task.perform (\_ -> GotGeometry word (Err (Http.BadStatus 404)))
                , if entry.spec then
                    Http.get { url = "circuits/" ++ word ++ "/spec.json", expect = Http.expectJson (GotSpec word) (Decode.map Just Spec.decoder) }

                  else
                    Task.perform (\_ -> GotSpec word (Ok Nothing)) (Task.succeed ())
                , if entry.base then
                    Http.get { url = "base/" ++ word ++ ".geojson", expect = Http.expectJson (GotBase word) (Decode.map Just Geometry.decoder) }

                  else
                    Task.perform (\_ -> GotBase word (Ok Nothing)) (Task.succeed ())
                ]
            )

        Nothing ->
            case manifest.circuits of
                first :: _ ->
                    if word == "" then
                        ( model, Nav.replaceUrl model.key ("#" ++ first.word) )

                    else
                        ( { model | shown = Just { word = word, geometry = Failed ("no circuit is called " ++ word), spec = Loaded Nothing, base = Loaded Nothing } }, Cmd.none )

                [] ->
                    ( model, Cmd.none )


mapShown : String -> (Shown -> Shown) -> Model -> Model
mapShown word f model =
    case model.shown of
        Just shown ->
            if shown.word == word then
                { model | shown = Just (f shown) }

            else
                model

        Nothing ->
            model


remote : Result Http.Error a -> Remote a
remote result =
    case result of
        Ok value ->
            Loaded value

        Err error ->
            Failed (httpError error)


httpError : Http.Error -> String
httpError error =
    case error of
        Http.BadUrl url ->
            "bad URL " ++ url

        Http.Timeout ->
            "timed out"

        Http.NetworkError ->
            "network error (is nix run .#viewer running?)"

        Http.BadStatus status ->
            "HTTP " ++ String.fromInt status

        Http.BadBody body ->
            "unreadable: " ++ body


fetchManifest : Cmd Msg
fetchManifest =
    Http.get { url = "circuits.json", expect = Http.expectJson GotManifest manifestDecoder }


manifestDecoder : Decoder Manifest
manifestDecoder =
    Decode.map2 Manifest
        (Decode.field "base" (Decode.nullable Decode.string))
        (Decode.field "circuits"
            (Decode.list
                (Decode.map4 Entry
                    (Decode.field "word" Decode.string)
                    (Decode.field "geometry" Decode.bool)
                    (Decode.field "spec" Decode.bool)
                    (Decode.field "base" Decode.bool)
                )
            )
        )


measureStage : Cmd Msg
measureStage =
    Browser.Dom.getElement "stage" |> Task.attempt GotStage


subscriptions : Model -> Sub Msg
subscriptions _ =
    Browser.Events.onResize (\_ _ -> Resized)



-- WHAT IS READ OFF A CIRCUIT


type alias Reading =
    { geometry : Geometry
    , spec : Maybe Spec
    , track : Track
    , lines : List Track3d.Line
    , sectors : List Track3d.Stretch
    , base : Maybe { lap : List Shape.Point, heights : Maybe (List Float), profile : Maybe (List { metres : Float, height : Float }) }
    }


reading : Geometry -> Maybe Spec -> Maybe Geometry -> Maybe Reading
reading geometry spec base =
    Track.fromGeometry geometry
        |> Maybe.map
            (\track ->
                { geometry = geometry
                , spec = spec
                , track = track
                , lines =
                    Maybe.map .lines spec
                        |> Maybe.withDefault []
                        |> List.filter (\( _, fig ) -> fig.metres > 0 && fig.metres < track.length)
                        |> List.map (\( name, fig ) -> { at = fig.metres, label = lineLabel name, colour = lineColour name })
                , sectors = sectorsOf geometry spec track
                , base = Maybe.andThen (baseIn track) base
                }
            )


{-| The geometry under review's predecessor, in the metres of the one under review:
both are turned through the same frame, so they lie on one another where they agree.
-}
baseIn : Track -> Geometry -> Maybe { lap : List Shape.Point, heights : Maybe (List Float), profile : Maybe (List { metres : Float, height : Float }) }
baseIn track base =
    Maybe.map
        (\outline ->
            let
                count =
                    List.length outline.coordinates

                heights =
                    outline.properties.heights
                        |> Maybe.andThen
                            (\hs ->
                                if List.length hs == count then
                                    Just hs

                                else
                                    Nothing
                            )
            in
            { lap = Track.lineIn track.frame outline.coordinates
            , heights = heights
            , profile =
                Maybe.map2 (List.map2 (\m h -> { metres = m, height = h }))
                    outline.properties.metres
                    heights
            }
        )
        base.outline


sectorsOf : Geometry -> Maybe Spec -> Track -> List Track3d.Stretch
sectorsOf geometry spec track =
    case Maybe.andThen (.properties >> .sectors) geometry.outline of
        Just { stretches } ->
            let
                ends =
                    List.foldl (\s acc -> (s + Maybe.withDefault 0 (List.head acc)) :: acc) [ 0 ] stretches |> List.reverse

                named =
                    Maybe.map .sectors spec |> Maybe.withDefault []

                nameAt i =
                    if List.length named == List.length stretches then
                        List.drop i named |> List.head

                    else
                        Nothing
            in
            List.map3
                (\i from to ->
                    { from = from
                    , to = min to track.length
                    , label = Maybe.map .name (nameAt i) |> Maybe.withDefault ("S" ++ String.fromInt (i + 1))
                    , colour =
                        Maybe.andThen .colour (nameAt i)
                            |> Maybe.withDefault (List.drop (modBy (List.length defaultSectorColours) i) defaultSectorColours |> List.head |> Maybe.withDefault "#fff")
                    }
                )
                (List.range 0 (List.length stretches - 1))
                ends
                (List.drop 1 ends)

        Nothing ->
            []


defaultSectorColours : List String
defaultSectorColours =
    [ "#175dd7", "#e2d702", "#e20258", "#14b86a" ]


lineLabel : String -> String
lineLabel name =
    case name of
        "start" ->
            "Start"

        "pitOut" ->
            "Pit out"

        "pitIn" ->
            "Pit in"

        "topSpeed" ->
            "TS"

        other ->
            if String.startsWith "intermediate" other then
                "i" ++ String.dropLeft (String.length "intermediate") other

            else
                other


lineColour : String -> String
lineColour name =
    case name of
        "start" ->
            "#a3e635"

        "pitOut" ->
            "#7dd3fc"

        "pitIn" ->
            "#7dd3fc"

        other ->
            if String.startsWith "intermediate" other then
                "#f8fafc"

            else
                "#c4b5fd"



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title =
        case model.shown of
            Just shown ->
                shown.word ++ " · circuit-maps-3d viewer"

            Nothing ->
                "circuit-maps-3d viewer"
    , body =
        [ div [ class "app" ]
            [ sidebar model
            , mainPane model
            ]
        ]
    }


sidebar : Model -> Html Msg
sidebar model =
    Html.aside [ class "sidebar" ]
        [ h1 [] [ text "circuit-maps-3d" ]
        , case model.manifest of
            Loading ->
                p [ class "muted" ] [ text "Loading circuits…" ]

            Failed error ->
                p [ class "error" ] [ text ("circuits.json: " ++ error) ]

            Loaded manifest ->
                div []
                    [ div [ class "picker" ]
                        [ select [ onInput Choose, HA.attribute "aria-label" "Circuit" ]
                            (List.map
                                (\entry ->
                                    option
                                        [ HA.value entry.word
                                        , HA.selected (Maybe.map .word model.shown == Just entry.word)
                                        ]
                                        [ text
                                            (entry.word
                                                ++ (if entry.geometry then
                                                        ""

                                                    else
                                                        " (no geometry)"
                                                   )
                                            )
                                        ]
                                )
                                manifest.circuits
                            )
                        , button [ onClick Reload, HA.title "Read the files again" ] [ text "↻ Reload" ]
                        ]
                    , case manifest.base of
                        Just ref ->
                            p [ class "muted small" ] [ text "Compared with ", Html.code [] [ text ref ], text " (dashed orange)" ]

                        Nothing ->
                            text ""
                    ]
        , case model.shown of
            Just shown ->
                details shown

            Nothing ->
                text ""
        ]


details : Shown -> Html Msg
details shown =
    case ( shown.geometry, shown.spec ) of
        ( Loaded geometry, spec ) ->
            let
                theSpec =
                    case spec of
                        Loaded s ->
                            s

                        _ ->
                            Nothing

                base =
                    case shown.base of
                        Loaded b ->
                            b

                        _ ->
                            Nothing

                checks =
                    Checks.run geometry theSpec (Track.fromGeometry geometry)
            in
            div []
                [ h2 [] [ text (Maybe.andThen .circuit theSpec |> Maybe.withDefault shown.word) ]
                , case spec of
                    Failed error ->
                        p [ class "error" ] [ text ("spec.json: " ++ error) ]

                    _ ->
                        text ""
                , case shown.base of
                    Failed error ->
                        p [ class "error" ] [ text ("base geometry: " ++ error) ]

                    _ ->
                        text ""
                , section []
                    [ Html.h3 [] [ text "Checks" ]
                    , ul [ class "checks" ] (List.map checkItem checks)
                    ]
                , propertiesTable geometry
                , Maybe.map specTables theSpec |> Maybe.withDefault (text "")
                , case ( base, Maybe.andThen (.outline >> Maybe.map .properties) base ) of
                    ( Just _, Just props ) ->
                        section []
                            [ Html.h3 [] [ text "Base" ]
                            , table [] [ tbody [] (List.filterMap identity [ row "surveyed_at" props.surveyedAt, row "lap_length_m" (Maybe.map String.fromFloat props.lapLength), row "points" (Maybe.map (List.length >> String.fromInt) props.metres) ]) ]
                            ]

                    _ ->
                        text ""
                ]

        ( Failed error, _ ) ->
            p [ class "error" ] [ text (shown.word ++ ".geojson: " ++ error) ]

        ( Loading, _ ) ->
            p [ class "muted" ] [ text "Loading…" ]


checkItem : Checks.Check -> Html Msg
checkItem check =
    let
        ( mark, kind ) =
            case check.status of
                Pass ->
                    ( "✓", "pass" )

                Warn ->
                    ( "!", "warn" )

                Fail ->
                    ( "✗", "fail" )

                Info ->
                    ( "i", "info" )
    in
    li [ class kind ]
        [ span [ class "mark" ] [ text mark ]
        , span []
            [ Html.strong [] [ text check.title ]
            , if String.isEmpty check.detail then
                text ""

              else
                span [ class "detail" ] [ text check.detail ]
            ]
        ]


propertiesTable : Geometry -> Html Msg
propertiesTable geometry =
    case geometry.outline of
        Just outline ->
            let
                props =
                    outline.properties
            in
            section []
                [ Html.h3 [] [ text "Geometry" ]
                , table []
                    [ tbody []
                        (List.filterMap identity
                            [ row "circuit" props.circuit
                            , row "basis" props.basis
                            , Maybe.map (\s -> tr [] [ th [] [ text "source" ], td [] [ a [ href s, HA.target "_blank", HA.rel "noopener" ] [ text (String.replace "https://www.openstreetmap.org/" "" s) ] ] ]) props.source
                            , row "license" props.license
                            , row "surveyed_at" props.surveyedAt
                            , row "direction" props.direction
                            , row "lap_length_m" (Maybe.map String.fromFloat props.lapLength)
                            , row "surveyed_length_m" (Maybe.map (\v -> String.fromFloat (toFloat (round (v * 100)) / 100)) props.surveyedLength)
                            , row "outline points" (Just (String.fromInt (List.length outline.coordinates)))
                            , row "pit lane points" (Maybe.map (.coordinates >> List.length >> String.fromInt) geometry.pitLane)
                            , row "sectors" (Maybe.map (\s -> String.join " / " (List.map String.fromFloat s.stretches) ++ Maybe.withDefault "" (Maybe.map (\src -> " (" ++ src ++ ")") s.source)) props.sectors)
                            , row "elevation" (Maybe.andThen .source props.elevation)
                            , row "elevation licence" (Maybe.andThen .license props.elevation)
                            , row "datum" (Maybe.andThen .datum props.elevation)
                            ]
                        )
                    ]
                ]

        Nothing ->
            text ""


specTables : Spec -> Html Msg
specTables spec =
    section []
        [ Html.h3 [] [ text "Spec" ]
        , table []
            [ tbody []
                (List.filterMap identity
                    [ row "season" (Maybe.map String.fromInt spec.season)
                    , row "issued" spec.issued
                    , row "corners" (Maybe.map String.fromInt spec.corners)
                    ]
                    ++ List.map (\( name, fig ) -> figureRow name fig) spec.lengths
                )
            ]
        , Html.h4 [] [ text "Lines" ]
        , table []
            [ tbody []
                (List.map (\( name, fig ) -> figureRow (lineLabel name) fig)
                    (List.sortBy (Tuple.second >> .metres) spec.lines)
                )
            ]
        ]


figureRow : String -> Spec.Figure -> Html Msg
figureRow name fig =
    tr []
        [ th [] [ text name ]
        , td [] [ text (String.fromFloat fig.metres ++ " m") ]
        , td [ class "muted small" ] [ text (Maybe.withDefault "" fig.printed) ]
        ]


row : String -> Maybe String -> Maybe (Html Msg)
row name =
    Maybe.map (\value -> tr [] [ th [] [ text name ], td [ HA.colspan 2 ] [ text value ] ])


mainPane : Model -> Html Msg
mainPane model =
    let
        current =
            model.shown
                |> Maybe.andThen
                    (\shown ->
                        case shown.geometry of
                            Loaded geometry ->
                                reading geometry
                                    (case shown.spec of
                                        Loaded s ->
                                            s

                                        _ ->
                                            Nothing
                                    )
                                    (case shown.base of
                                        Loaded b ->
                                            b

                                        _ ->
                                            Nothing
                                    )

                            _ ->
                                Nothing
                    )
    in
    Html.main_ [ class "main" ]
        [ toolbar model current
        , div [ class "stage-wrap" ]
            [ Html.node "drag-surface"
                ([ HA.id "stage"
                 , class
                    ("stage "
                        ++ (if model.drag == Nothing then
                                "idle"

                            else
                                "held"
                           )
                    )
                 , HA.tabindex 0
                 , HA.attribute "aria-label" "Circuit in 3D: drag to turn, right-drag or shift-drag to pan, scroll to zoom, arrow keys to turn"
                 , HE.on "pointerdown"
                    (Decode.map5 Grab
                        (Decode.field "pointerId" Decode.int)
                        (Decode.field "button" Decode.int)
                        (Decode.field "shiftKey" Decode.bool)
                        (Decode.field "clientX" Decode.float)
                        (Decode.field "clientY" Decode.float)
                    )
                 , HE.on "pointerup" (Decode.map Drop (Decode.field "pointerId" Decode.int))
                 , HE.on "pointercancel" (Decode.map Drop (Decode.field "pointerId" Decode.int))
                 , HE.preventDefaultOn "wheel" (Decode.map (\dy -> ( Wheel dy, True )) (Decode.field "deltaY" Decode.float))
                 , HE.preventDefaultOn "keydown"
                    (Decode.field "key" Decode.string
                        |> Decode.map (\key -> ( Key key, String.startsWith "Arrow" key ))
                    )
                 ]
                    ++ (case model.drag of
                            Just _ ->
                                [ HE.on "pointermove"
                                    (Decode.map3 Move
                                        (Decode.field "pointerId" Decode.int)
                                        (Decode.field "clientX" Decode.float)
                                        (Decode.field "clientY" Decode.float)
                                    )
                                ]

                            Nothing ->
                                []
                       )
                )
                [ case current of
                    Just r ->
                        Track3d.view model.stage
                            model.camera
                            { track = r.track
                            , steep = model.steep
                            , layers = model.layers
                            , lines = r.lines
                            , sectors = r.sectors
                            , cursor = model.cursor
                            , base = Maybe.map (\b -> { lap = b.lap, heights = b.heights }) r.base
                            }

                    Nothing ->
                        text ""
                ]
            , div [ class "hint" ] [ text "drag: turn · right/shift-drag: pan · scroll: zoom · arrows/+/−/0" ]
            ]
        , case current of
            Just r ->
                div [ class "lower" ]
                    [ cursorBar model r
                    , Profile.view
                        { track = r.track
                        , lines = r.lines
                        , sectors = r.sectors
                        , base =
                            if model.layers.base then
                                Maybe.andThen .profile r.base

                            else
                                Nothing
                        , cursor = model.cursor
                        , onCursor = SetCursor
                        }
                    ]

            Nothing ->
                text ""
        ]


toolbar : Model -> Maybe Reading -> Html Msg
toolbar model current =
    let
        hasHeights =
            Maybe.map (.track >> .relief >> (/=) Nothing) current |> Maybe.withDefault False

        hasBase =
            Maybe.map (.base >> (/=) Nothing) current |> Maybe.withDefault False
    in
    div [ class "toolbar" ]
        [ div [ class "group" ]
            [ button [ onClick ResetView ] [ text "Reset view" ]
            , button [ onClick TopView ] [ text "Top" ]
            , button [ onClick (Zoom 1.25) ] [ text "+" ]
            , button [ onClick (Zoom 0.8) ] [ text "−" ]
            , span [ class "muted small" ]
                [ text
                    (String.fromInt (round (Angle.inDegrees model.camera.elevation))
                        ++ "° · ×"
                        ++ String.fromFloat (toFloat (round (model.camera.zoom * 10)) / 10)
                    )
                ]
            ]
        , div [ class "group" ]
            [ toggle "Sectors" .sectors (\l v -> { l | sectors = v }) model.layers
            , toggle "Lines" .lines (\l v -> { l | lines = v }) model.layers
            , toggle "Pit lane" .pitLane (\l v -> { l | pitLane = v }) model.layers
            , toggle "Points" .points (\l v -> { l | points = v }) model.layers
            , toggle "Arrows" .arrows (\l v -> { l | arrows = v }) model.layers
            , toggle "Risers" .risers (\l v -> { l | risers = v }) model.layers
            , if hasBase then
                toggle "Base" .base (\l v -> { l | base = v }) model.layers

              else
                text ""
            ]
        , if hasHeights then
            label [ class "group steep" ]
                [ text "Height ×"
                , input
                    [ HA.type_ "range"
                    , HA.min "1"
                    , HA.max "10"
                    , HA.step "0.5"
                    , HA.value (String.fromFloat model.steep)
                    , onInput (String.toFloat >> Maybe.withDefault 1 >> SetSteep)
                    ]
                    []
                , span [ class "value" ] [ text (String.fromFloat model.steep) ]
                ]

          else
            span [ class "muted small" ] [ text "no heights: drawn flat" ]
        ]


toggle : String -> (Layers -> Bool) -> (Layers -> Bool -> Layers) -> Layers -> Html Msg
toggle name get set layers =
    label [ class "toggle" ]
        [ input [ HA.type_ "checkbox", HA.checked (get layers), onClick (Toggle get set) ] []
        , text name
        ]


cursorBar : Model -> Reading -> Html Msg
cursorBar model r =
    let
        track =
            r.track
    in
    div [ class "cursor-bar" ]
        [ input
            [ HA.type_ "range"
            , HA.min "0"
            , HA.max (String.fromFloat track.length)
            , HA.step "1"
            , HA.value (String.fromFloat (Maybe.withDefault 0 model.cursor))
            , onInput (String.toFloat >> Maybe.withDefault 0 >> SetCursor)
            , HA.attribute "aria-label" "Cursor round the lap"
            ]
            []
        , case model.cursor of
            Just metres ->
                span [ class "cursor-readout" ]
                    [ text (cursorText r metres)
                    , button [ onClick ClearCursor, class "link" ] [ text "clear" ]
                    ]

            Nothing ->
                span [ class "muted small" ] [ text "Drag the slider or the profile to place a cursor round the lap" ]
        ]


cursorText : Reading -> Float -> String
cursorText r metres =
    let
        track =
            r.track

        nearest =
            List.indexedMap Tuple.pair track.marks
                |> List.sortBy (\( _, m ) -> abs (m.metres - metres))
                |> List.head

        sector =
            List.filter (\s -> metres >= s.from && metres < s.to) r.sectors |> List.head |> Maybe.map .label

        position =
            Shape.at (Length.meters metres) track.shape
    in
    String.join " · "
        (List.filterMap identity
            [ Just (String.fromFloat (toFloat (round (metres * 10)) / 10) ++ " m")
            , Maybe.map (\h -> "height " ++ String.fromFloat (toFloat (round (h * 10)) / 10) ++ " m") (Track.heightAt track metres)
            , sector
            , Maybe.map (\( i, m ) -> "nearest point #" ++ String.fromInt i ++ " (" ++ String.fromFloat (toFloat (round (m.metres * 10)) / 10) ++ " m)") nearest
            , Just ("x " ++ String.fromInt (round position.x) ++ ", y " ++ String.fromInt (round position.y))
            ]
        )
