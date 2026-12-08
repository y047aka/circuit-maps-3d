module Circuit.Checks exposing (Check, Status(..), run)

{-| What a reviewer reads a geometry against: the README's profile, the spec it was
stretched to, and a few readings of its own shape that no fence makes -- how steep its
heights get between two points, how far apart its points stand, whether the pit lane
meets the lap, whether the lap runs the way it says.

These are not the pipeline's refusals (`src/Geometry.flix` and the fences are): they
are what to look at, so a warning is a question rather than a failure.

@docs Check, Status, run

-}

import Circuit.Geometry exposing (Geometry)
import Circuit.Shape exposing (Point)
import Circuit.Spec as Spec exposing (Spec)
import Circuit.Track as Track exposing (Orientation(..), Track)


type Status
    = Pass
    | Warn
    | Fail
    | Info


type alias Check =
    { status : Status
    , title : String
    , detail : String
    }


run : Geometry -> Maybe Spec -> Maybe Track -> List Check
run geometry spec track =
    case geometry.outline of
        Nothing ->
            [ { status = Fail, title = "No outline", detail = "the file holds no feature whose role is outline (roles: " ++ String.join ", " geometry.roles ++ ")" } ]

        Just outline ->
            let
                props =
                    outline.properties

                count =
                    List.length outline.coordinates
            in
            List.filterMap identity
                [ Just (pitLaneCheck geometry)
                , Just (metresCheck count props.metres)
                , Maybe.map2 lapEndCheck props.lapLength props.metres
                , Just (closesCheck outline.coordinates)
                , Just (specLengthCheck props.lapLength spec)
                , Just (sectorsCheck props.lapLength props.sectors spec)
                , Maybe.map linesCheck (Maybe.map2 Tuple.pair spec props.lapLength)
                , Maybe.map2 stretchCheck props.lapLength props.surveyedLength
                , Just (heightsCheck count props.heights geometry)
                , Maybe.map (directionCheck props.direction) track
                , Maybe.andThen gradientCheck track
                , Maybe.map spacingCheck track
                , Maybe.andThen pitJoinCheck track
                , Just (frameCheck props.frame)
                ]


pitLaneCheck : Geometry -> Check
pitLaneCheck geometry =
    case geometry.pitLane of
        Just pit ->
            { status = Pass, title = "Pit lane", detail = String.fromInt (List.length pit.coordinates) ++ " points" }

        Nothing ->
            { status = Fail, title = "No pit lane", detail = "the file holds no feature whose role is pit_lane" }


metresCheck : Int -> Maybe (List Float) -> Check
metresCheck count metres =
    case metres of
        Nothing ->
            { status = Fail, title = "No metres", detail = "the outline carries no metres; the lap is drawn measured along its own line" }

        Just ms ->
            if List.length ms /= count then
                { status = Fail, title = "Metres out of step", detail = String.fromInt (List.length ms) ++ " metres for " ++ String.fromInt count ++ " points" }

            else if List.head ms /= Just 0 then
                { status = Fail, title = "Metres do not start at 0", detail = "the first point stands at " ++ metresText (Maybe.withDefault 0 (List.head ms)) }

            else
                case firstDrop ms of
                    Just i ->
                        { status = Fail, title = "Metres go backwards", detail = "at point " ++ String.fromInt i }

                    Nothing ->
                        { status = Pass, title = "Metres", detail = String.fromInt count ++ " points, ascending from 0" }


lapEndCheck : Float -> List Float -> Check
lapEndCheck lapLength metres =
    case List.reverse metres |> List.head of
        Just last ->
            if abs (last - lapLength) > 0.1 then
                { status = Fail, title = "Lap does not end at its length", detail = "the last metre is " ++ metresText last ++ ", lap_length_m is " ++ metresText lapLength }

            else
                { status = Pass, title = "Lap ends at lap_length_m", detail = metresText lapLength }

        Nothing ->
            { status = Fail, title = "No metres", detail = "" }


closesCheck : List { lat : Float, lon : Float } -> Check
closesCheck coordinates =
    if List.head coordinates == List.head (List.reverse coordinates) then
        { status = Pass, title = "Lap closes", detail = "its last place is its first" }

    else
        { status = Fail, title = "Lap does not close", detail = "its last place is not its first" }


specLengthCheck : Maybe Float -> Maybe Spec -> Check
specLengthCheck lapLength spec =
    case ( lapLength, Maybe.andThen Spec.centerline spec ) of
        ( Just published, Just centerline ) ->
            if abs (published - centerline) > 0.05 then
                { status = Fail, title = "Lap differs from the spec", detail = "lap_length_m " ++ metresText published ++ ", spec centerline " ++ metresText centerline }

            else
                { status = Pass, title = "Lap matches the spec's centerline", detail = metresText centerline }

        ( Nothing, _ ) ->
            { status = Fail, title = "No lap_length_m", detail = "" }

        ( Just _, Nothing ) ->
            { status = Warn, title = "No spec centerline", detail = "circuits/<word>/spec.json is missing or names no lengths.centerline" }


sectorsCheck : Maybe Float -> Maybe { source : Maybe String, stretches : List Float } -> Maybe Spec -> Check
sectorsCheck lapLength sectors spec =
    let
        implied =
            Maybe.map2
                (\lines l ->
                    let
                        stops =
                            0 :: lines ++ [ l ]
                    in
                    List.map2 (\a b -> b - a) stops (List.drop 1 stops)
                )
                (Maybe.andThen Spec.intermediates spec)
                lapLength
    in
    case ( sectors, implied ) of
        ( Just { stretches }, Just expected ) ->
            if List.length stretches /= List.length expected || List.any (\( a, b ) -> abs (a - b) > 0.05) (List.map2 Tuple.pair stretches expected) then
                { status = Fail, title = "Sectors differ from the spec", detail = list stretches ++ " against the intermediates' " ++ list expected }

            else
                { status = Pass, title = "Sectors match the intermediates", detail = list stretches }

        ( Just { stretches }, Nothing ) ->
            if Maybe.map (\l -> abs (List.sum stretches - l) > 0.05) lapLength == Just True then
                { status = Fail, title = "Sectors do not add up to the lap", detail = list stretches }

            else
                { status = Warn, title = "Sectors not in the spec", detail = "the file carries " ++ list stretches ++ " and the spec no intermediates" }

        ( Nothing, Just expected ) ->
            { status = Fail, title = "No sectors", detail = "the spec's intermediates imply " ++ list expected }

        ( Nothing, Nothing ) ->
            { status = Info, title = "No sectors", detail = "neither the file nor the spec has intermediates" }


linesCheck : ( Spec, Float ) -> Check
linesCheck ( spec, lapLength ) =
    let
        outside =
            List.filter (\( _, fig ) -> fig.metres < 0 || fig.metres > lapLength) spec.lines
    in
    if List.isEmpty outside then
        { status = Pass, title = "Spec lines on the lap", detail = String.fromInt (List.length spec.lines) ++ " lines, all within 0–" ++ metresText lapLength }

    else
        { status = Fail, title = "Spec lines off the lap", detail = String.join ", " (List.map Tuple.first outside) }


stretchCheck : Float -> Float -> Check
stretchCheck published surveyed =
    let
        share =
            (published - surveyed) / surveyed * 100

        detail =
            "surveyed " ++ metresText surveyed ++ " → published " ++ metresText published ++ " (" ++ signed share ++ "%)"
    in
    if abs share > 1 then
        { status = Warn, title = "Lap stretched by over 1%", detail = detail }

    else
        { status = Pass, title = "Stretch", detail = detail }


heightsCheck : Int -> Maybe (List Float) -> Geometry -> Check
heightsCheck count heights geometry =
    let
        pit =
            Maybe.map (.properties >> .heights) geometry.pitLane |> Maybe.withDefault Nothing

        pitCount =
            Maybe.map (.coordinates >> List.length) geometry.pitLane |> Maybe.withDefault 0
    in
    case ( heights, pit ) of
        ( Nothing, Nothing ) ->
            { status = Info, title = "No heights", detail = "the lap is drawn flat" }

        ( Just hs, Just ps ) ->
            if List.length hs /= count then
                { status = Fail, title = "Heights out of step", detail = String.fromInt (List.length hs) ++ " heights for the outline's " ++ String.fromInt count ++ " points" }

            else if List.length ps /= pitCount then
                { status = Fail, title = "Pit heights out of step", detail = String.fromInt (List.length ps) ++ " heights for the pit lane's " ++ String.fromInt pitCount ++ " points" }

            else
                let
                    all =
                        hs ++ ps
                in
                { status = Pass
                , title = "Heights"
                , detail =
                    metresText (Maybe.withDefault 0 (List.minimum all))
                        ++ " – "
                        ++ metresText (Maybe.withDefault 0 (List.maximum all))
                        ++ " (range "
                        ++ metresText (Maybe.withDefault 0 (List.maximum all) - Maybe.withDefault 0 (List.minimum all))
                        ++ ")"
                }

        _ ->
            { status = Fail, title = "Heights on one line only", detail = "one line carries elevation_m and the other does not" }


directionCheck : Maybe String -> Track -> Check
directionCheck said track =
    let
        drawn =
            case Track.orientation track of
                Clockwise ->
                    "clockwise"

                CounterClockwise ->
                    "counter_clockwise"
    in
    case said of
        Just word ->
            if word == drawn then
                { status = Pass, title = "Direction", detail = word ++ ", as the line runs" }

            else
                { status = Fail, title = "Direction disagrees", detail = "the file says " ++ word ++ "; the line runs " ++ drawn }

        Nothing ->
            { status = Fail, title = "No direction", detail = "the line runs " ++ drawn }


{-| The steepest climb or drop between two neighbouring points, taken over at least
20 m: nearer points would turn a height's own centimetres into a slope, while a sampled
height that jumps still comes out steep over 20 m.
-}
gradientCheck : Track -> Maybe Check
gradientCheck track =
    let
        pairs =
            List.map2 Tuple.pair track.marks (List.drop 1 track.marks)
                |> List.filterMap
                    (\( a, b ) ->
                        case ( a.height, b.height ) of
                            ( Just ha, Just hb ) ->
                                let
                                    run_ =
                                        sqrt ((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
                                in
                                Just ( abs (hb - ha) / max 20 run_ * 100, a.metres )

                            _ ->
                                Nothing
                    )

        steepest =
            List.sortBy (Tuple.first >> negate) pairs |> List.head
    in
    Maybe.map
        (\( grade, at ) ->
            { status =
                if grade > 20 then
                    Warn

                else
                    Pass
            , title = "Steepest gradient"
            , detail = String.fromFloat (toFloat (round (grade * 10)) / 10) ++ "% at " ++ metresText at
            }
        )
        steepest


spacingCheck : Track -> Check
spacingCheck track =
    let
        gaps =
            List.map2 (\a b -> ( b.metres - a.metres, a.metres )) track.marks (List.drop 1 track.marks)

        widest =
            List.sortBy (Tuple.first >> negate) gaps |> List.head
    in
    case widest of
        Just ( gap, at ) ->
            { status = Info, title = "Widest gap between points", detail = metresText gap ++ " from " ++ metresText at }

        Nothing ->
            { status = Info, title = "No points", detail = "" }


{-| How far each end of the pit lane stands from the lap: an end that does not meet it is
a pit lane cut short, or chained to the wrong way.
-}
pitJoinCheck : Track -> Maybe Check
pitJoinCheck track =
    case ( List.head track.pitLane, List.head (List.reverse track.pitLane) ) of
        ( Just first, Just last ) ->
            let
                lap =
                    List.map (\m -> { x = m.x, y = m.y }) track.marks

                entry =
                    distanceToLine lap first

                exit =
                    distanceToLine lap last

                detail =
                    "ends " ++ metresText entry ++ " and " ++ metresText exit ++ " from the lap"
            in
            Just
                { status =
                    if max entry exit > 30 then
                        Warn

                    else
                        Pass
                , title = "Pit lane meets the lap"
                , detail = detail
                }

        _ ->
            Nothing


frameCheck : Maybe { origin : { lat : Float, lon : Float }, parallel : Float } -> Check
frameCheck frame =
    case frame of
        Just { origin, parallel } ->
            { status = Pass, title = "Frame", detail = "origin " ++ String.fromFloat origin.lat ++ ", " ++ String.fromFloat origin.lon ++ "; parallel " ++ String.fromFloat (toFloat (round (parallel * 100000)) / 100000) }

        Nothing ->
            { status = Fail, title = "No frame", detail = "drawn about its first place instead" }


distanceToLine : List Point -> Point -> Float
distanceToLine line p =
    List.map2 (distanceToSegment p) line (List.drop 1 line)
        |> List.minimum
        |> Maybe.withDefault 0


distanceToSegment : Point -> Point -> Point -> Float
distanceToSegment p a b =
    let
        dx =
            b.x - a.x

        dy =
            b.y - a.y

        lengthSquared =
            dx * dx + dy * dy

        t =
            if lengthSquared == 0 then
                0

            else
                clamp 0 1 (((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared)
    in
    sqrt ((a.x + t * dx - p.x) ^ 2 + (a.y + t * dy - p.y) ^ 2)


firstDrop : List Float -> Maybe Int
firstDrop values =
    List.map2 (>) values (List.drop 1 values)
        |> List.indexedMap Tuple.pair
        |> List.filter Tuple.second
        |> List.head
        |> Maybe.map (Tuple.first >> (+) 1)


metresText : Float -> String
metresText m =
    String.fromFloat (toFloat (round (m * 10)) / 10) ++ " m"


list : List Float -> String
list values =
    "[" ++ String.join ", " (List.map (\v -> String.fromFloat (toFloat (round (v * 100)) / 100)) values) ++ "]"


signed : Float -> String
signed value =
    let
        rounded =
            toFloat (round (value * 1000)) / 1000
    in
    if rounded > 0 then
        "+" ++ String.fromFloat rounded

    else
        String.fromFloat rounded
