module View.Track3d exposing
    ( Camera, initCamera, rotate, zoomBy, panBy, topDown
    , Scene, Layers, Line, Stretch
    , view
    )

{-| The circuit raised off the ground it was surveyed on and seen through a perspective
camera: the drawing of elm-motorsport-analysis's `Motorsport.Chart.Tracker3d`, ported
with the race taken out (no cars, no standings) and what a review of the data wants put
in -- the lines the spec places, the sectors in their map colours, every surveyed point,
a cursor round the lap, the geometry it replaces laid beside it, and a zoom.

The lap keeps its own shape, in the metres the file's frame projects it to, and is set
above the plane it was surveyed on. A circuit whose geometry carries heights stands at
them, its lowest point where a flat lap stands, drawn `steep` times over. What turns it is
a frame, and what draws it is SVG, projected point by point.

@docs Camera, initCamera, rotate, zoomBy, panBy, topDown
@docs Scene, Layers, Line, Stretch
@docs view

-}

import Angle exposing (Angle)
import Camera3d exposing (Camera3d)
import Circuit.Relief as Relief
import Circuit.Shape as Shape exposing (Point)
import Circuit.Track as Track exposing (Orientation(..), Track)
import Length
import Point2d
import Point3d exposing (Point3d)
import Point3d.Projection as Projection
import Quantity exposing (Unitless)
import Rectangle2d exposing (Rectangle2d)
import Svg exposing (Svg, circle, g, line, polygon, polyline, svg, text, text_)
import Svg.Attributes as SA exposing (class, dominantBaseline, fill, points, stroke, strokeDasharray, strokeLinejoin, strokeWidth, textAnchor, viewBox)
import View.Tiers as Tiers



-- HOW THE MAP IS HELD


{-| How the map is looked at: the azimuth spins it round the vertical, the elevation
lifts the eye towards overhead, and the zoom and pan move the fitted drawing in its box.
-}
type alias Camera =
    { azimuth : Angle
    , elevation : Angle
    , zoom : Float
    , pan : { x : Float, y : Float }
    }


{-| Turned a quarter from the flat map and lifted a little, so it reads as a thing in
space before it is touched.
-}
initCamera : Camera
initCamera =
    { azimuth = Angle.degrees -90
    , elevation = Angle.degrees 26
    , zoom = 1
    , pan = { x = 0, y = 0 }
    }


{-| Straight down, north up: the flat map, for reading the lap against a map.
-}
topDown : Camera -> Camera
topDown c =
    { c | azimuth = Angle.degrees -90, elevation = Angle.degrees 87 }


{-| Roll the map towards the right by, and lift the eye towards overhead by, a pointer's
travel in pixels.
-}
rotate : Float -> Float -> Camera -> Camera
rotate right rise c =
    { c
        | azimuth = Quantity.difference c.azimuth (Angle.degrees (right * perPixel))
        , elevation = lifted (Quantity.plus c.elevation (Angle.degrees (rise * perPixel)))
    }


perPixel : Float
perPixel =
    0.45


{-| The eye's height above the plane the lap lies in. Overhead is the flat map again;
it stops short of straight down, where the frame turns over.
-}
lifted : Angle -> Angle
lifted =
    Quantity.clamp (Angle.degrees 4) (Angle.degrees 87)


{-| Zoom by a factor about the middle of the box: the pan is scaled with it, so what
stands in the middle stays there.
-}
zoomBy : Float -> Camera -> Camera
zoomBy factor c =
    let
        next =
            clamp 0.5 40 (c.zoom * factor)

        k =
            next / c.zoom
    in
    { c | zoom = next, pan = { x = c.pan.x * k, y = c.pan.y * k } }


{-| Move the drawing by a pointer's travel in the page's pixels, in a box `width` wide.
-}
panBy : Float -> Float -> Float -> Camera -> Camera
panBy width dx dy c =
    let
        perPx =
            box.w / max 1 width
    in
    { c | pan = { x = c.pan.x + dx * perPx, y = c.pan.y + dy * perPx } }


{-| The eye's distance from the lap, in the lap's own radii (as in the analysis app:
the near side of the lap comes out about a quarter bigger than the far side).
-}
eyeDistance : Float
eyeDistance =
    8.2



-- WHAT IS DRAWN


{-| A line across the lap, `at` metres round it from the finish line.
-}
type alias Line =
    { at : Float
    , label : String
    , colour : String
    }


{-| A stretch of the lap between two distances round it.
-}
type alias Stretch =
    { from : Float
    , to : Float
    , label : String
    , colour : String
    }


type alias Layers =
    { pitLane : Bool
    , risers : Bool
    , points : Bool
    , lines : Bool
    , sectors : Bool
    , arrows : Bool
    , base : Bool
    }


{-| `base` is another geometry's lap -- the one this replaces -- already turned into this
track's metres, with its heights where it has them.
-}
type alias Scene =
    { track : Track
    , steep : Float
    , layers : Layers
    , lines : List Line
    , sectors : List Stretch
    , cursor : Maybe Float
    , base : Maybe { lap : List Point, heights : Maybe (List Float) }
    }



-- THE BOX AND THE EYE


type alias Space =
    ()


{-| The screen the scene is projected onto: three across to one high. The drawing is
fitted to whatever box it stands in; every projected point is said against this screen.
-}
box : { w : Float, h : Float }
box =
    { w = 1800, h = 600 }


frameOf : { width : Float, height : Float } -> { w : Float, h : Float }
frameOf { width, height } =
    { w = box.w, h = box.w * height / max 1 width }


screen : Rectangle2d Unitless Space
screen =
    Rectangle2d.from
        (Point2d.unitless (negate (box.w / 2)) (negate (box.h / 2)))
        (Point2d.unitless (box.w / 2) (box.h / 2))


cameraOf : Camera -> Camera3d Unitless Space
cameraOf m =
    Camera3d.orbitZ
        { focalPoint = Point3d.origin
        , azimuth = m.azimuth
        , elevation = m.elevation
        , distance = Quantity.float eyeDistance
        , projection = Camera3d.Perspective
        , fov = Camera3d.angle (Angle.degrees 30)
        }


type alias Shot =
    { x : Float
    , y : Float
    , depth : Float
    }


project : Camera3d Unitless Space -> Point3d Unitless Space -> Shot
project eye point =
    let
        ( x, y ) =
            Projection.toScreenSpace eye screen point |> Point2d.coordinates
    in
    { x = Quantity.toFloat x
    , y = negate (Quantity.toFloat y)
    , depth = Projection.depth eye point |> Quantity.toFloat
    }


{-| How many screen units one unit of the scene comes to at one depth.
-}
atDepth : Camera3d Unitless Space -> Shot -> Float
atDepth eye shot =
    box.h / (2 * Camera3d.frustumSlope eye * shot.depth)



-- FITTING THE DRAWING TO ITS BOX


type alias Place =
    { k : Float
    , dx : Float
    , dy : Float
    , frame : { w : Float, h : Float }
    , zoom : Float
    , pan : { x : Float, y : Float }
    }


fitOf : Camera -> { w : Float, h : Float } -> List Shot -> Place
fitOf c frame shots =
    case ( List.map .x shots, List.map .y shots ) of
        ( [], _ ) ->
            { k = 1, dx = 0, dy = 0, frame = frame, zoom = c.zoom, pan = c.pan }

        ( xs, ys ) ->
            let
                x0 =
                    Maybe.withDefault 0 (List.minimum xs)

                x1 =
                    Maybe.withDefault 0 (List.maximum xs)

                y0 =
                    Maybe.withDefault 0 (List.minimum ys)

                y1 =
                    Maybe.withDefault 0 (List.maximum ys)
            in
            { k =
                min (frame.w * room / max (x1 - x0) 0.001)
                    (frame.h * room / max (y1 - y0) 0.001)
            , dx = -(x0 + x1) / 2
            , dy = -(y0 + y1) / 2
            , frame = frame
            , zoom = c.zoom
            , pan = c.pan
            }


room : Float
room =
    0.9


place : Place -> Shot -> Shot
place p shot =
    { x = p.frame.w / 2 + p.zoom * p.k * (shot.x + p.dx) + p.pan.x
    , y = p.frame.h / 2 + p.zoom * p.k * (shot.y + p.dy) + p.pan.y
    , depth = shot.depth
    }


{-| A scene length in the box's units.
-}
scaled : Place -> Float -> Float
scaled p length =
    length * p.k * p.zoom



-- THE SCENE


{-| How far the lap stands above the plane it was surveyed on, and how wide the band it
is drawn as: shares of the lap's own half.
-}
lift : Float
lift =
    0.1


bandWidth : Float
bandWidth =
    0.03


labelOffset : Float
labelOffset =
    0.075


labelSize : Float
labelSize =
    0.045


type alias Lifted =
    { x : Float
    , y : Float
    , rise : Float
    }


type alias Size =
    { centre : Point, half : Float }


view : { width : Float, height : Float } -> Camera -> Scene -> Svg msg
view surface c scene =
    let
        track =
            scene.track

        eye =
            cameraOf c

        lowest =
            Maybe.map (Relief.lowest >> Length.inMeters) track.relief

        riseOf h =
            case lowest of
                Just low ->
                    (h - low) * scene.steep

                Nothing ->
                    0

        riseAt metres =
            Track.heightAt track metres |> Maybe.map riseOf |> Maybe.withDefault 0

        lap =
            Track.liftedLap scene.steep track
                |> List.map (\m -> { x = m.x, y = m.y, rise = m.rise })

        loop =
            opened lap

        size =
            sizeOf (loop ++ List.map flat track.pitLane)

        ground =
            List.map (project eye << groundAt size) loop

        ribbon =
            List.map (project eye << raisedAt size) (bandOf size loop)

        fit =
            fitOf c (frameOf surface) (ground ++ ribbon)

        shot =
            project eye >> place fit

        -- The side of the line away from the infield: to the left of the way the lap
        -- runs for a lap driven clockwise, to the right for one driven the other way.
        -- `y` runs south here, so the left of a heading (hx, hy) is (hy, -hx).
        outwardSign =
            case Track.orientation track of
                Clockwise ->
                    1

                CounterClockwise ->
                    -1

        outward position =
            { x = outwardSign * position.heading.y, y = outwardSign * negate position.heading.x }

        onLap metres =
            let
                position =
                    Shape.at (Length.meters metres) track.shape
            in
            ( { x = position.x, y = position.y, rise = riseAt metres }, position )

        off share standing position =
            let
                out =
                    outward position
            in
            raisedAt size
                { x = position.x + out.x * share * size.half
                , y = position.y + out.y * share * size.half
                , rise = standing.rise
                }

        across width metres =
            let
                ( standing, position ) =
                    onLap metres
            in
            ( shot (off width standing position), shot (off (negate width) standing position) )

        pitLine =
            case track.pitHeights of
                Just hs ->
                    List.map2 (\p h -> { x = p.x, y = p.y, rise = riseOf h }) track.pitLane hs

                Nothing ->
                    List.map flat track.pitLane

        slice from to =
            let
                ( a, _ ) =
                    onLap from

                ( b, _ ) =
                    onLap (to - 0.001)
            in
            (a
                :: List.filterMap
                    (\m ->
                        if m.metres > from && m.metres < to then
                            Just { x = m.x, y = m.y, rise = m.rise }

                        else
                            Nothing
                    )
                    (Track.liftedLap scene.steep track)
            )
                ++ [ b ]

        baseLine =
            case scene.base of
                Just base ->
                    case base.heights of
                        Just hs ->
                            List.map2 (\p h -> { x = p.x, y = p.y, rise = riseOf h }) base.lap hs

                        Nothing ->
                            List.map flat base.lap

                Nothing ->
                    []

        arrow metres =
            let
                ( standing, position ) =
                    onLap metres

                s =
                    bandWidth * 0.8 * size.half

                h =
                    position.heading

                n =
                    { x = h.y, y = negate h.x }

                at dx dy =
                    shot
                        (raisedAt size
                            { x = position.x + h.x * dx * s + n.x * dy * s
                            , y = position.y + h.y * dx * s + n.y * dy * s
                            , rise = standing.rise
                            }
                        )
            in
            [ at 1 0, at -0.7 0.7, at -0.3 0, at -0.7 -0.7 ]

        lineLabel tier metres =
            let
                ( standing, position ) =
                    onLap metres
            in
            shot (off (bandWidth * (1.6 + 1.8 * toFloat tier)) standing position)

        sectorLabel metres =
            let
                ( standing, position ) =
                    onLap metres

                here =
                    project eye (off labelOffset standing position)
            in
            ( place fit here, labelSize * atDepth eye here )

        layers =
            scene.layers
    in
    svg
        [ viewBox ("0 0 " ++ String.fromFloat fit.frame.w ++ " " ++ String.fromFloat fit.frame.h)
        , class "track3d"
        ]
        [ polysegment "rgba(255,255,255,0.14)" 3 [] (closed (List.map (place fit) ground))
        , when layers.pitLane <|
            polysegment "rgba(255,255,255,0.08)" 3 [] (List.map (shot << groundAt size) pitLine)
        , when layers.risers <|
            g []
                (every (riserStride loop) loop
                    |> List.map (\p -> segment "rgba(255,255,255,0.12)" 2 ( shot (groundAt size p), shot (raisedAt size p) ))
                )
        , polygon
            [ fill "rgba(255,255,255,0.13)"
            , stroke "rgba(255,255,255,0.4)"
            , strokeWidth "3"
            , strokeLinejoin "round"
            , points (pointsOf (List.map (place fit) ribbon))
            ]
            []
        , when layers.pitLane <|
            polysegment "#7dd3fc" 3 [] (List.map (shot << raisedAt size) pitLine)
        , when layers.sectors <|
            g []
                (List.map
                    (\s -> polysegment s.colour 4 [] (List.map (shot << raisedAt size) (slice s.from s.to)))
                    scene.sectors
                )
        , when (layers.base && not (List.isEmpty baseLine)) <|
            polysegment "#fb923c" 2.5 [ strokeDasharray "10 6" ] (List.map (shot << raisedAt size) baseLine)
        , when layers.arrows <|
            g []
                (arrowsAt track.length
                    |> List.map (\m -> polygon [ fill "rgba(255,255,255,0.55)", points (pointsOf (arrow m)) ] [])
                )
        , when layers.points <|
            g []
                (List.map
                    (\p ->
                        let
                            at =
                                shot (raisedAt size p)
                        in
                        circle [ SA.cx (f at.x), SA.cy (f at.y), SA.r "2.6", fill "#fde047" ] []
                    )
                    loop
                )
        , when layers.lines <|
            g []
                (List.map
                    (\( tier, l ) ->
                        let
                            labelAt =
                                lineLabel tier l.at
                        in
                        g []
                            [ segment l.colour 4 (across (bandWidth * 0.9) l.at)
                            , text_
                                [ SA.x (f labelAt.x)
                                , SA.y (f labelAt.y)
                                , SA.fontSize "17"
                                , textAnchor "middle"
                                , dominantBaseline "central"
                                , fill l.colour
                                , class "label"
                                ]
                                [ text l.label ]
                            ]
                    )
                    (Tiers.tiered (track.length * 0.02) scene.lines)
                )
        , segment "#fff" 6 (across (bandWidth * 0.8) 0)
        , when layers.sectors <|
            g []
                (List.map
                    (\s ->
                        let
                            ( at, em ) =
                                sectorLabel ((s.from + s.to) / 2)
                        in
                        text_
                            [ SA.x (f at.x)
                            , SA.y (f at.y)
                            , SA.fontSize (f (clamp 12 60 (scaled fit em)))
                            , textAnchor "middle"
                            , dominantBaseline "central"
                            , fill s.colour
                            , class "label"
                            ]
                            [ text s.label ]
                    )
                    scene.sectors
                )
        , case scene.cursor of
            Just metres ->
                let
                    ( standing, _ ) =
                        onLap metres

                    top =
                        shot (raisedAt size standing)

                    foot =
                        shot (groundAt size standing)
                in
                g []
                    [ segment "#f472b6" 2 ( foot, top )
                    , circle [ SA.cx (f top.x), SA.cy (f top.y), SA.r "8", fill "#f472b6", stroke "#fff", strokeWidth "2" ] []
                    ]

            Nothing ->
                text ""
        ]


when : Bool -> Svg msg -> Svg msg
when shown drawing =
    if shown then
        drawing

    else
        text ""


{-| Where the arrows that say which way the lap runs stand: a dozen round it, the first
just past the finish line.
-}
arrowsAt : Float -> List Float
arrowsAt length =
    List.range 0 11 |> List.map (\i -> length * (0.02 + toFloat i / 12))


riserStride : List a -> Int
riserStride loop =
    max 1 (List.length loop // 120)


every : Int -> List a -> List a
every n list =
    case list of
        [] ->
            []

        first :: rest ->
            first :: every n (List.drop (n - 1) rest)


flat : Point -> Lifted
flat p =
    { x = p.x, y = p.y, rise = 0 }


{-| The lap as the two edges of a band, one way round the outside and back round the
inside. Both edges run one mark past the end, so the band has no wedge missing at the
finish line.
-}
bandOf : Size -> List Lifted -> List Lifted
bandOf size loop =
    let
        seams =
            List.map2 Tuple.pair loop (normals loop) |> closed

        edge share =
            List.map (\( p, n ) -> { p | x = p.x + n.x * share * size.half, y = p.y + n.y * share * size.half }) seams
    in
    edge (bandWidth / 2) ++ List.reverse (edge (negate (bandWidth / 2)))


normals : List { a | x : Float, y : Float } -> List Point
normals loop =
    List.map2
        (\from to -> normalize { x = negate (to.y - from.y), y = to.x - from.x })
        (previous loop)
        (following loop)


normalize : Point -> Point
normalize v =
    let
        length =
            sqrt (v.x * v.x + v.y * v.y)
    in
    if length == 0 then
        { x = 0, y = 0 }

    else
        { x = v.x / length, y = v.y / length }


following : List a -> List a
following list =
    List.drop 1 list ++ List.take 1 list


previous : List a -> List a
previous list =
    List.take 1 (List.reverse list) ++ List.drop 1 list


{-| A lap whose last mark stands on its first, without the repeat.
-}
opened : List { a | x : Float, y : Float } -> List { a | x : Float, y : Float }
opened lap =
    case ( List.head lap, List.reverse lap |> List.head ) of
        ( Just first, Just last ) ->
            if abs (first.x - last.x) < 0.001 && abs (first.y - last.y) < 0.001 then
                List.take (List.length lap - 1) lap

            else
                lap

        _ ->
            lap


{-| The plane's `y` runs north and the drawing's south, the way a map is looked at from
above: turned over, the circuit would be its own mirror image.
-}
groundAt : Size -> { a | x : Float, y : Float } -> Point3d Unitless Space
groundAt size p =
    planeAt 0 size p


raisedAt : Size -> Lifted -> Point3d Unitless Space
raisedAt size p =
    planeAt (lift + p.rise / size.half) size p


planeAt : Float -> Size -> { a | x : Float, y : Float } -> Point3d Unitless Space
planeAt height size p =
    Point3d.unitless
        ((p.x - size.centre.x) / size.half)
        (negate ((p.y - size.centre.y) / size.half))
        height


sizeOf : List { a | x : Float, y : Float } -> Size
sizeOf points =
    let
        x0 =
            Maybe.withDefault 0 (List.minimum (List.map .x points))

        x1 =
            Maybe.withDefault 0 (List.maximum (List.map .x points))

        y0 =
            Maybe.withDefault 0 (List.minimum (List.map .y points))

        y1 =
            Maybe.withDefault 0 (List.maximum (List.map .y points))
    in
    { centre = { x = (x0 + x1) / 2, y = (y0 + y1) / 2 }
    , half = max 1 (max (x1 - x0) (y1 - y0) / 2)
    }



-- DRAWING


closed : List a -> List a
closed list =
    list ++ List.take 1 list


segment : String -> Float -> ( Shot, Shot ) -> Svg msg
segment colour width ( from, to ) =
    line
        [ SA.x1 (f from.x)
        , SA.y1 (f from.y)
        , SA.x2 (f to.x)
        , SA.y2 (f to.y)
        , stroke colour
        , strokeWidth (String.fromFloat width)
        , SA.strokeLinecap "round"
        ]
        []


polysegment : String -> Float -> List (Svg.Attribute msg) -> List { a | x : Float, y : Float } -> Svg msg
polysegment colour width extra points_ =
    polyline
        ([ stroke colour
         , strokeWidth (String.fromFloat width)
         , fill "none"
         , strokeLinejoin "round"
         , SA.strokeLinecap "round"
         , points (pointsOf points_)
         ]
            ++ extra
        )
        []


pointsOf : List { a | x : Float, y : Float } -> String
pointsOf =
    List.map (\pt -> f pt.x ++ "," ++ f pt.y)
        >> String.join " "


{-| A coordinate to a tenth of a box unit: enough for the drawing, and a quarter of the
bytes of every digit a float carries.
-}
f : Float -> String
f value =
    String.fromFloat (toFloat (round (value * 10)) / 10)
