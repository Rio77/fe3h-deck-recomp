# Steam Deck LCD | 1.0.3 frente a f4f1d12

La candidata mantiene aproximadamente 60 FPS en las dos vistas. No hay ahorro de batería demostrable. La pequeña mejora del percentil 99 en el mapa se repitió en tres pares. En el monasterio se repitió en dos. No se puede atribuir el efecto a un parche individual.

| Escena | Versión | FPS | p95 ms | p99 ms | 1 % bajo FPS | >20 ms | >33,33 ms | APU W | Batería W |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Mapa táctico | 9e92ca4 | 59,937 | 17,293 | 17,654 | 55,25 | 6 | 1 | 7,554 | 12,434 |
| Mapa táctico | f4f1d12 | 59,936 | 17,278 | 17,599 | 55,72 | 0 | 0 | 7,552 | 12,431 |
| Monasterio | 9e92ca4 | 59,933 | 17,950 | 18,694 | 51,88 | 27 | 0 | 8,731 | 13,380 |
| Monasterio | f4f1d12 | 59,932 | 17,873 | 18,613 | 52,09 | 18 | 1 | 8,706 | 13,396 |

Los recuentos son totales de tres ventanas de 180 s por versión y escena. Las demás columnas promedian tres mediciones. El 1 % bajo usa el inverso del tiempo medio de los fotogramas más lentos. En el monasterio hubo un intervalo superior a 33,33 ms solo en la candidata. Revisar si se repite en movimiento antes de promoverla.

## Método y límites

SteamOS, Vulkan RADV, pantalla interna, ventana de 1280 × 720, match, FSR desactivado, 60 FPS, brillo 9830, volumen del juego a cero, mismo AppRun. Copias de partidas del capítulo 1. Orden AB, BA, AB por escenario. Preparar la vista y mover la cámara antes de la ventana medida. Comenzar en el fotograma 6000. Esperar hasta 16900 para guardar la traza. Verificar las capturas y los registros. No se observaron dibujos omitidos ni compilaciones durante las ventanas medidas.

Las dos compilaciones añaden el mismo registro en RAM con SDL_GetTicksNS en el punto de presentación de device.c. Se mide el intervalo entre llamadas del emulador, no el barrido de la pantalla. Muestrear corriente y tensión de BAT1 y potencia de amdgpu cada segundo, con la alimentación externa desconectada. Alinear el tiempo de SDL con el primer muestreo del proceso de forma aproximada. Temperatura media entre 66 y 69 °C. Los recorridos consumieron cerca de 0,62 Wh en batalla y 0,67 Wh en el monasterio. Las diferencias entre versiones quedan dentro de la variación de las pasadas.

La suite sintética de Linux y las pruebas de copia, archivos de sistema y eventos pasaron. La AppImage sin instrumentación llegó al fotograma 600 con sus bibliotecas incluidas. No extrapolar a combate animado, recorridos continuos, Parte II, eShop, Online, suspensión, pantallas externas u otras GPU. El filtro de texto recibe metadatos de compatibilidad, no listas de palabras.

Para la siguiente prueba, aislar #78 y guest_copy, medir cargas frías y perfilar las transferencias antes de considerar #76, #80 y #83. Mantener la afinidad, los ajustes de shaders y la resolución originales mientras no se demuestre un cuello de botella.
