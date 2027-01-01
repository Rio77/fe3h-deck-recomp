# Pruebas de Vulkan en movimiento y combate

**Resultado experimental.** Mantener la candidata anterior como referencia. La nueva ruta no demostró ahorro de batería ni 60 FPS sostenidos. No se ha actualizado la instalación gestionada.

## Comparación en Steam Deck LCD

Referencia B con f4f1d12 y candidata C con aa38717. Misma instrumentación temporal de presentación en RAM, fuera del ejecutable normal. Orden B C C B B C en cada escenario. Tres pasadas de 5400 fotogramas por versión y escenario, unos 90 s por pasada. Partida de capítulo 1, AppRun, Vulkan RADV, ventana a 1280 × 720, match, 60 FPS, FSR apagado, sin generación de fotogramas, volumen del juego a cero, brillo 9830 y alimentación externa desconectada. El promedio de corriente por tensión se calcula a partir de muestras de BAT1 cada segundo. La potencia de amdgpu corresponde a la APU. El reloj de SDL se alinea aproximadamente con el inicio del proceso. No se hicieron capturas dentro de las ventanas medidas.

| Escena | Versión | FPS | p95 ms | p99 ms | 1 % bajo FPS | >20 ms | >33,33 ms | APU W | Batería W |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Monasterio | B | 59,816 | 18,209 | 19,228 | 48,462 | 69 | 0 | 8,915 | 14,227 |
| Monasterio | C | 59,838 | 18,172 | 19,241 | 48,571 | 73 | 0 | 8,957 | 14,313 |
| Combate | B | 59,422 | 17,873 | 21,861 | 42,070 | 552 | 6 | 8,751 | 14,385 |
| Combate | C | 59,410 | 17,860 | 21,969 | 42,091 | 576 | 6 | 8,637 | 14,366 |

Los recuentos suman tres pasadas. Las demás columnas promedian cada métrica por pasada. El 1 % bajo es el inverso del tiempo medio de los 54 fotogramas más lentos por pasada. Temperaturas medias de 67,5 a 69,8 °C con diferencias inferiores a 1 °C dentro de cada par.

- Monasterio, fotogramas 3400 a 8800. Avanzar y retroceder en el comedor con giros alternos de cámara. Se verificó el desplazamiento mediante capturas de diagnóstico. La colisión con el mobiliario y el muestreo de los mandos provocaron diferencias de trayectoria. Las diferencias de potencia entre pasadas superan la diferencia entre medias.
- Combate, fotogramas 6150 a 11550. Esperar tras avanzar la unidad, terminar turno, avanzar diálogo, ataques enemigos y vuelta al turno del jugador. En la ventana aproximada de ataques de 9800 a 11400, B dio 59,395 FPS y C 59,324. El p99 pasó de 23,039 a 23,087 ms y los intervalos de más de 20 ms de 160 a 193. Ambas versiones omitieron operaciones de cómputo durante algunos efectos. Investigar la disponibilidad del pipeline en la primera invocación. No atribuir todos los tirones a esa causa.

## Cambios y límites

- Adaptación parcial de #83 de FE3H Recomp. Copia contigua si el paso de filas y capas lo permite. Evitar el contenido anterior solo para una imagen 2D de color totalmente reemplazada, sin escalado, datos de vídeo pendientes, profundidad, capas adicionales, multimuestreo o mipmaps. Mantener barreras y bloqueos de Linux.
- Reutilizar la huella de fragmentos solo tras comparar el contenido. Reutilizar el cálculo del traductor y activar traducción estructurada para bb0d7676c3a9cd19. El registro confirmó tres bloques sin bucles. El shader 3c6cdd99b3f79977 ya usaba esta ruta. No se cambió precisión ni resolución.
- En tres fotogramas de diagnóstico, bb0d7676c3a9cd19 representó 13,5–18 % en B y 13,9–14,4 % en C. Los recuentos de dibujo difieren. El tiempo incluye trabajo asociado y no demuestra una mejora independiente.
- La prueba compara el conjunto de cambios. Ambas versiones compartían el directorio de caché y las listas de precalentamiento. El cambio posterior 85c0d12 separa listas por versión del traductor. Se valida por arranque separado, fuera de los datos de rendimiento de la tabla. No se evaluaron otras GPU ni sesiones prolongadas.

En el segundo arranque de 85c0d12 se precalentaron 3 shaders de cómputo, 26 programas y 30 pipelines desde la lista nueva. Se conservaron las listas anteriores. Ambos arranques alcanzaron el fotograma 700. La suite sintética de Linux pasó.
