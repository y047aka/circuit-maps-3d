module Circuit.Track exposing
    ( Track, Mark, fromGeometry, lineIn
    , liftedLap, heightAt, orientation, Orientation(..)
    )

{-| A geometry turned into what the view draws: the lap and the pit lane in metres
on the plane, through the frame the file carries -- the same turn a consumer makes
(`Circuit.Geodesy`, copied from elm-motorsport-analysis) -- and the heights beside
them where the file has one per point.

Where the file's `metres` cannot be used (missing, the wrong count, or going
backwards) the lap is measured along its own line instead, so the drawing still
stands; `Circuit.Checks` is what says it happened.

@docs Track, Mark, fromGeometry, lineIn
@docs liftedLap, heightAt, orientation, Orientation

-}

import Angle
import Circuit.Geodesy as Geodesy exposing (Frame)
import Circuit.Geometry exposing (Geometry, Place)
import Circuit.Relief as Relief exposing (Relief)
import Circuit.Shape as Shape exposing (Point, Shape)
import Length


type alias Track =
    { frame : Frame
    , shape : Shape
    , marks : List Mark
    , pitLane : List Point
    , pitHeights : Maybe (List Float)
    , relief : Maybe Relief
    , length : Float
    , metresFromFile : Bool
    }


{-| A point of the lap: where it stands in metres, how far round the lap, and how high
if the file says.
-}
type alias Mark =
    { x : Float
    , y : Float
    , metres : Float
    , height : Maybe Float
    }


fromGeometry : Geometry -> Maybe Track
fromGeometry geometry =
    case geometry.outline of
        Just outline ->
            if List.length outline.coordinates < 2 then
                Nothing

            else
                let
                    props =
                        outline.properties

                    frame =
                        frameOf props.frame outline.coordinates

                    points =
                        lineIn frame outline.coordinates

                    count =
                        List.length points

                    ( metres, fromFile ) =
                        case props.metres of
                            Just given ->
                                if List.length given == count && ascending given then
                                    ( given, True )

                                else
                                    ( measured points, False )

                            Nothing ->
                                ( measured points, False )

                    heights =
                        props.heights |> Maybe.andThen (onePer count)

                    pit =
                        Maybe.map .coordinates geometry.pitLane |> Maybe.withDefault []

                    pitHeights =
                        geometry.pitLane
                            |> Maybe.andThen (.properties >> .heights)
                            |> Maybe.andThen (onePer (List.length pit))

                    marks =
                        List.map3
                            (\p m h -> { x = p.x, y = p.y, metres = m, height = h })
                            points
                            metres
                            (case heights of
                                Just hs ->
                                    List.map Just hs

                                Nothing ->
                                    List.repeat count Nothing
                            )
                in
                Just
                    { frame = frame
                    , shape =
                        Shape.fromMarks
                            (List.map (\m -> { x = m.x, y = m.y, metres = Length.meters m.metres }) marks)
                    , marks = marks
                    , pitLane = lineIn frame pit
                    , pitHeights = pitHeights
                    , relief =
                        Maybe.map
                            (\hs ->
                                Relief.fromHeights
                                    { lap = List.map2 (\m h -> { metres = Length.meters m, height = Length.meters h }) metres hs
                                    , pitLane = List.map Length.meters (Maybe.withDefault [] pitHeights)
                                    }
                            )
                            heights
                    , length = List.reverse metres |> List.head |> Maybe.withDefault 0
                    , metresFromFile = fromFile
                    }

        Nothing ->
            Nothing


{-| Degrees turned into a track's metres: east along `x`, south along `y`.
-}
lineIn : Frame -> List Place -> List Point
lineIn frame =
    List.map (\p -> Geodesy.project frame { lat = Angle.degrees p.lat, lon = Angle.degrees p.lon })


{-| The file's own frame, or -- for a file that carries none -- one about its first
place and its mean parallel, so that it can still be looked at.
-}
frameOf : Maybe { origin : Place, parallel : Float } -> List Place -> Frame
frameOf given places =
    let
        ( origin, parallel ) =
            case ( given, places ) of
                ( Just f, _ ) ->
                    ( f.origin, f.parallel )

                ( Nothing, first :: _ ) ->
                    ( first, List.sum (List.map .lat places) / toFloat (List.length places) )

                ( Nothing, [] ) ->
                    ( { lat = 0, lon = 0 }, 0 )
    in
    Geodesy.frame
        { origin = { lat = Angle.degrees origin.lat, lon = Angle.degrees origin.lon }
        , parallel = Angle.degrees parallel
        }


onePer : Int -> List a -> Maybe (List a)
onePer count list =
    if List.length list == count then
        Just list

    else
        Nothing


ascending : List Float -> Bool
ascending list =
    List.map2 (<=) list (List.drop 1 list) |> List.all identity


measured : List Point -> List Float
measured points =
    List.map2 (\a b -> sqrt ((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)) points (List.drop 1 points)
        |> List.foldl (\step acc -> (step + Maybe.withDefault 0 (List.head acc)) :: acc) [ 0 ]
        |> List.reverse


{-| How high the lap stands `metres` round it, where the file has heights.
-}
heightAt : Track -> Float -> Maybe Float
heightAt track metres =
    Maybe.map (Relief.at (Length.meters metres) >> Length.inMeters) track.relief


{-| The lap's marks, each with how far above the lowest height of the circuit it
stands, drawn `steep` times over.
-}
liftedLap : Float -> Track -> List { x : Float, y : Float, metres : Float, rise : Float }
liftedLap steep track =
    let
        lowest =
            Maybe.map (Relief.lowest >> Length.inMeters) track.relief |> Maybe.withDefault 0
    in
    List.map
        (\m ->
            { x = m.x
            , y = m.y
            , metres = m.metres
            , rise =
                case m.height of
                    Just h ->
                        (h - lowest) * steep

                    Nothing ->
                        0
            }
        )
        track.marks


type Orientation
    = Clockwise
    | CounterClockwise


{-| Which way the lap runs as it is drawn, north up: read off its own line, so it can
be held against the `direction` the file says.
-}
orientation : Track -> Orientation
orientation track =
    let
        points =
            List.map (\m -> { x = m.x, y = m.y }) track.marks

        -- `y` runs south, so the shoelace sum comes out positive for a loop that runs
        -- clockwise on the map.
        area =
            List.map2 (\a b -> a.x * b.y - b.x * a.y) points (List.drop 1 points ++ List.take 1 points)
                |> List.sum
    in
    if area > 0 then
        Clockwise

    else
        CounterClockwise
